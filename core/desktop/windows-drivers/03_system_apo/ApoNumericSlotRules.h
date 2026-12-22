// ApoNumericSlotRules.h — System APO v22 稳定槽位的纯规则。
//
// 供 ApoEngineHost 与 apo_engine_test 共用：host 的 numCount 钳制与
// 「本槽是否可应用」不再散落在 worker 内联逻辑里，便于门禁直接单测。
#pragma once

#include <cstdint>
#include <cstring>

#include "ApoParamIndex.h"

namespace apo_slot_rules {

constexpr uint32_t kCapacity = APO_VALUES_CAPACITY;

/// 块头 numCount 的防御性钳制：越界值不得让 worker 循环越过预留容量。
constexpr uint32_t ClampNumCount(uint32_t count) {
    return count > kCapacity ? kCapacity : count;
}

/// 该槽是否可应用：须在上界内，且 id 非空、非退役占位。
inline bool IsApplicableSlot(uint32_t slot, uint32_t numLimit) {
    /* [RV22 C-03] 规则自洽：调用方忘钳 numLimit 也不越界读；拒空 id。 */
    numLimit = ClampNumCount(numLimit);
    if (slot >= numLimit) return false;
    const char* id = kApoNumParamIds[slot];
    return id != nullptr && id[0] != '\0' &&
           std::strncmp(id, "__retired_", 10) != 0;
}

}  // namespace apo_slot_rules
