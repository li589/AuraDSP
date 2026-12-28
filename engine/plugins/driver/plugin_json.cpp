#include "plugin_json.h"

#include "plugin_host.h"

#include <cstdint>
#include <cstdio>
#include <sstream>

namespace auradsp {

std::string escapeJsonString(const std::string& input) {
    // PLG-63: validate UTF-8; invalid bytes become U+FFFD instead of
    // emitting raw bytes that make the whole JSON unparseable. Valid
    // sequences pass through unchanged.
    std::string out;
    out.reserve(input.size() + 8);
    auto hex4 = [&out](unsigned v) {
        char buf[8];
        std::snprintf(buf, sizeof(buf), "\\u%04x", v);
        out += buf;
    };
    for (size_t i = 0; i < input.size();) {
        unsigned char c = static_cast<unsigned char>(input[i]);
        switch (c) {
            case '"':  out += "\\\""; ++i; continue;
            case '\\': out += "\\\\"; ++i; continue;
            case '\b': out += "\\b"; ++i; continue;
            case '\f': out += "\\f"; ++i; continue;
            case '\n': out += "\\n"; ++i; continue;
            case '\r': out += "\\r"; ++i; continue;
            case '\t': out += "\\t"; ++i; continue;
            default: break;
        }
        if (c < 0x20) { hex4(c); ++i; continue; }
        if (c < 0x80) { out.push_back(static_cast<char>(c)); ++i; continue; }
        size_t n = (c & 0xE0) == 0xC0 ? 2 : (c & 0xF0) == 0xE0 ? 3 : (c & 0xF8) == 0xF0 ? 4 : 0;
        uint32_t cp = n == 2 ? (c & 0x1F) : n == 3 ? (c & 0x0F) : n == 4 ? (c & 0x07) : 0;
        bool ok = n > 0 && i + n <= input.size();
        for (size_t k = 1; ok && k < n; ++k) {
            unsigned char cc = static_cast<unsigned char>(input[i + k]);
            if ((cc & 0xC0) != 0x80) ok = false;
            else cp = (cp << 6) | (cc & 0x3F);
        }
        if (ok) {
            const uint32_t minCp = n == 2 ? 0x80 : n == 3 ? 0x800 : 0x10000;
            ok = cp >= minCp && cp <= 0x10FFFF && !(cp >= 0xD800 && cp <= 0xDFFF);
        }
        if (!ok) { hex4(0xFFFD); ++i; continue; }
        out.append(input, i, n);
        i += n;
    }
    return out;
}

std::string PluginMetadata::toJson() const {
    std::ostringstream ss;
    ss << "{"
       << "\"path\":\"" << escapeJsonString(path) << "\","
       << "\"id\":\"" << escapeJsonString(id) << "\","
       << "\"name\":\"" << escapeJsonString(name) << "\","
       << "\"bundleName\":\"" << escapeJsonString(bundleName) << "\","
       << "\"vendor\":\"" << escapeJsonString(vendor) << "\","
       << "\"version\":\"" << escapeJsonString(version) << "\","
       << "\"category\":\"" << escapeJsonString(category) << "\","
       << "\"description\":\"" << escapeJsonString(description) << "\","
       << "\"format\":\"" << (format == PluginFormat::VST3
                                 ? "VST3"
                                 : (format == PluginFormat::CLAP
                                        ? "CLAP"
                                        : (format == PluginFormat::VST2 ? "VST2" : "Unknown")))
       << "\","
       << "\"is64Bit\":" << (is64Bit ? "true" : "false") << ","
       << "\"latency\":" << latency << ","
       << "\"isCompatible\":" << (isCompatible ? "true" : "false") << ","
       << "\"errorMessage\":\"" << escapeJsonString(errorMessage) << "\","
       << "\"binaryPlatform\":\"" << escapeJsonString(binaryPlatform) << "\","
       << "\"binaryArch\":\"" << escapeJsonString(binaryArch) << "\","
       << "\"fromQuickScan\":" << (fromQuickScan ? "true" : "false") << ","
       << "\"hasEditor\":" << (hasEditor ? "true" : "false")
       << "}";
    return ss.str();
}

} // namespace auradsp
