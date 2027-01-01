#pragma once
// 插件 bundle 内二进制解析。格式驱动只传入自己的扩展名。

#include <string>

namespace auradsp {

/* 解析 bundle 内的真实二进制。Windows 探测顺序按宿主架构：x64 宿主
 * x86_64-win → x86-win → arm64-win；ARM64 宿主 arm64-win → x86_64-win
 * → x86-win。outArch 非空时写入命中目录名，未命中留空。 */
std::string resolvePluginBundleBinary(const std::string& bundlePath,
                                     const char* lowerExtension,
                                     std::string* outArch = nullptr);

} // namespace auradsp
