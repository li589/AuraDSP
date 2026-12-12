#include <algorithm>
#include "plugins/driver/plugin_chain_component.h"
#include "plugins/plugin_limits.h"

#include <new>

namespace auradsp {

PluginChainComponent::PluginChainComponent() = default;
PluginChainComponent::~PluginChainComponent() = default;

bool PluginChainComponent::prepare(double sampleRate, uint32_t maxBlockSize) {
    if (maxBlockSize == 0) return false;

    if (!m_host) {
        m_host.reset(new (std::nothrow) PluginHostManager());
        if (!m_host) return false;
    }
    m_host->updateFormat(sampleRate, maxBlockSize);

    /* E16：平面专用工作缓冲（m_chanIn/m_chanOut/m_work 系列共 8 块）随平面
     * process() 一并删除——交错路径全部原地工作，无额外缓冲需求。 */
    if (m_maxBlock == maxBlockSize) return true;
    m_maxBlock = maxBlockSize;

    /* 延迟线不在 create 阶段预分配：绝大多数会话没有插件（默认槽位全空），
     * PDC 缓冲纯属浪费。首次挂载某个槽时由控制线程 ensureDelayLines(slot)
     * 补建，早于插件发布为 active，音频线程仍零分配。 */
    return true;
}

bool PluginChainComponent::ensureDelayLines(size_t slot) noexcept {
    if (slot >= m_multiDelayLines.size()) return false;
    const uint32_t bit = 1u << slot;
    if ((m_delaysReadyMask.load(std::memory_order_acquire) & bit) != 0) {
        return true;
    }
    if (!m_multiDelayLines[slot].prepare(MultiDelayLine::kMaxDelay)) return false;
    /* 失败时不置位，下次挂载仍会重试；已分配的槽位不会重复 prepare。 */
    m_delaysReadyMask.fetch_or(bit, std::memory_order_release);
    return true;
}

void PluginChainComponent::reset() {
    if (!m_host) return;
    for (size_t slot = 0; slot < PluginHostManager::kMaxPluginSlots; ++slot) {
        m_host->unloadPluginSlot(slot);
    }
    /* [审查 L7] 延迟线与 m_lastMasks 的复位不在控制线程直改：
     * 只置位，RT 在下个块首统一执行（组件随即销毁时该位随对象
     * 消亡，无副作用）。 */
    m_rtResetPending.store(true, std::memory_order_release);
}

/* E16：平面 4 参 process() 已删除（Phase 3 重构前遗留死路径，全库无生产
 * 调用方；其立体声硬边界是 F-8b 记录的误路由隐患）。链路统一入口为
 * processInterleavedN()，见头文件注释。 */

void PluginChainComponent::setEnabled(bool enable) noexcept {
    const bool previous = m_chainEnabled.exchange(enable, std::memory_order_acq_rel);
    if (enable && !previous) {
        /* 关闭期间延迟线只进不出，内容已陈旧；重启用时全量复位，
         * 首块按「无延迟历史」重建，避免旧音频注入。[审查 L7]
         * 复位不在控制线程直改延迟线/m_lastMasks（与 RT 并发），
         * 只置位 m_rtResetPending——RT 在首个启用块的块首消费，
         * 「首块无延迟历史」语义不变。 */
        m_rtResetPending.store(true, std::memory_order_release);
    }
}

void PluginChainComponent::processInterleaved(int stage, float* interleaved,
                                               uint32_t frames) noexcept {
    processInterleavedN(stage, interleaved, frames, 2);
}

void PluginChainComponent::processInterleavedN(int stage, float* interleaved,
                                                uint32_t frames,
                                                uint32_t channels) noexcept {
    if (!m_host || !interleaved || frames == 0 || frames > m_maxBlock ||
        channels == 0) {
        return;
    }
    // PLG-24/26: >8ch passes through whole; clamping the stride
    // would process a misaligned subset of the interleaved block.
    if (channels > auradsp::limits::kBusChannels) return;
    /* 链级开关：关闭时插件（含 PDC）整体不进路径，纯直通。 */
    if (!m_chainEnabled.load(std::memory_order_acquire)) return;
    /* [审查 L7] 块首消费控制线程的复位请求：延迟线与 m_lastMasks
     * 的复位统一在 RT 线程执行，与下方 mask 变化复位同口径。 */
    if (m_rtResetPending.exchange(false, std::memory_order_acq_rel)) {
        for (size_t slot = 0; slot < PluginHostManager::kMaxPluginSlots; ++slot) {
            m_multiDelayLines[slot].reset();
            m_lastMasks[slot] = 0;
        }
    }
    if (!stageHasActiveOrPdc(stage)) return;

    const bool pdc = m_pdcEnabled.load(std::memory_order_acquire);
    for (size_t slot = 0; slot < PluginHostManager::kMaxPluginSlots; ++slot) {
        if (!m_host->hasActivePluginSlot(slot) ||
            m_host->getInsertStageSlot(slot) != stage) {
            continue;
        }
        uint32_t mask = m_host->getChannelMaskSlot(slot) & ((1u << channels) - 1u);
        if (mask == 0) continue;
        if (mask != m_lastMasks[slot]) {
            m_multiDelayLines[slot].reset();
            m_lastMasks[slot] = mask;
        }

        const bool bypassed = m_host->isBypassedSlot(slot);
        if (pdc) {
            m_multiDelayLines[slot].setDelay(m_host->getLatencySlot(slot));
            if (bypassed) {
                m_multiDelayLines[slot].process(interleaved, frames, channels, mask);
            } else {
                m_multiDelayLines[slot].pushOnly(interleaved, frames, channels, mask);
            }
        }
        if (bypassed) continue;

        m_host->processSlotInterleaved(slot, interleaved, frames, channels, mask);
    }
}

void PluginChainComponent::setChannelHint(int channels) noexcept {
    if (!m_host) return;
    m_host->setChannelHint(channels);
}

void PluginChainComponent::setBypass(int slot, bool bypassValue) noexcept {
    if (!m_host || slot < 0 ||
        slot >= static_cast<int>(PluginHostManager::kMaxPluginSlots)) {
        return;
    }
    m_host->setBypassSlot(static_cast<size_t>(slot), bypassValue);
}

bool PluginChainComponent::bypass(int slot) const noexcept {
    if (!m_host || slot < 0 ||
        slot >= static_cast<int>(PluginHostManager::kMaxPluginSlots)) {
        return true;
    }
    return m_host->isBypassedSlot(static_cast<size_t>(slot));
}

uint32_t PluginChainComponent::latency(int slot) const noexcept {
    if (!m_host || slot < 0 ||
        slot >= static_cast<int>(PluginHostManager::kMaxPluginSlots)) {
        return 0;
    }
    return m_host->getLatencySlot(static_cast<size_t>(slot));
}

uint32_t PluginChainComponent::stageLatency(int stage) const noexcept {
    if (!m_host) return 0;
    /* 链关闭 = 插件不进路径，不得贡献 PDC 延迟补偿量。 */
    if (!m_chainEnabled.load(std::memory_order_acquire)) return 0;
    const bool pdc = m_pdcEnabled.load(std::memory_order_acquire);
    uint32_t total = 0;
    for (size_t slot = 0; slot < PluginHostManager::kMaxPluginSlots; ++slot) {
        if (m_host->hasActivePluginSlot(slot) &&
            m_host->getChannelMaskSlot(slot) != 0 &&
            m_host->getInsertStageSlot(slot) == stage &&
            (pdc || !m_host->isBypassedSlot(slot))) {
            total += (std::min)(m_host->getLatencySlot(slot),
                                 MultiDelayLine::kMaxDelay);
        }
    }
    return total;
}

uint32_t PluginChainComponent::totalLatency() const noexcept {
    if (!m_host) return 0;
    if (!m_chainEnabled.load(std::memory_order_acquire)) return 0;
    const bool pdc = m_pdcEnabled.load(std::memory_order_acquire);
    uint32_t total = 0;
    for (size_t slot = 0; slot < PluginHostManager::kMaxPluginSlots; ++slot) {
        if (m_host->hasActivePluginSlot(slot) &&
            m_host->getChannelMaskSlot(slot) != 0 &&
            (pdc || !m_host->isBypassedSlot(slot))) {
            total += (std::min)(m_host->getLatencySlot(slot),
                                 MultiDelayLine::kMaxDelay);
        }
    }
    return total;
}

bool PluginChainComponent::hasActive(int slot) const noexcept {
    if (!m_host || slot < 0 ||
        slot >= static_cast<int>(PluginHostManager::kMaxPluginSlots)) {
        return false;
    }
    return m_host->hasActivePluginSlot(static_cast<size_t>(slot));
}

bool PluginChainComponent::stageHasActive(int stage) const noexcept {
    if (!m_host) return false;
    for (size_t slot = 0; slot < PluginHostManager::kMaxPluginSlots; ++slot) {
        if (m_host->hasActivePluginSlot(slot) &&
            m_host->getChannelMaskSlot(slot) != 0 &&
            !m_host->isBypassedSlot(slot) &&
            m_host->getInsertStageSlot(slot) == stage) {
            return true;
        }
    }
    return false;
}

bool PluginChainComponent::stageHasActiveOrPdc(int stage) const noexcept {
    if (!m_host) return false;
    const bool pdc = m_pdcEnabled.load(std::memory_order_acquire);
    for (size_t slot = 0; slot < PluginHostManager::kMaxPluginSlots; ++slot) {
        if (m_host->hasActivePluginSlot(slot) &&
            m_host->getInsertStageSlot(slot) == stage &&
            (pdc || !m_host->isBypassedSlot(slot))) {
            return true;
        }
    }
    return false;
}

} // namespace auradsp
