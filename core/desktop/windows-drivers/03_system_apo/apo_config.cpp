// apo_config.cpp — AuraAPO 端点挂载管理 CLI（apo_config.py 的原生移植，
// 真机报告 2026-11-09 §2.3 方案 A：去除 Python 运行时依赖）。
//
// 语义与 apo_config.py 1:1 对齐（注册表 Child APOs 隔离快照、!KEY /
// !VALUE 哨兵、复合槽 MULTI_SZ、双层备份、心跳握手、服务重启、
// --json 输出形状与退出码），Python 版保留为开发参照。差异仅两处：
//  ① 端点枚举直接调 auraapo_inspect 库（不再子进程跑 apo_inspect.exe）；
//  ② DLL/备份目录按 exe 所在目录解析（安装布局 driver/ 与开发布局
//     out/<Config> 均成立），不再依赖仓库相对路径推导。
//
// 安全守则与 Python 版相同：变更前先落双层备份；卸载按快照精确
// 还原原始厂商 APO；物理声卡挂载必须 --force；写操作必须 --yes。
#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwctype>
#include <fcntl.h>
#include <functional>
#include <io.h>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "ApoInspector.h"
#include "AuraHeartbeat.h"

namespace {

// ---------------------------------------------------------------------------
// 常量（与 apo_config.py 对齐）
// ---------------------------------------------------------------------------

#include <aclapi.h>

#include "apo_install_plan.h"

const wchar_t* kOurClsid = L"{415AD8ED-7A45-4F4F-AC69-043830EBC174}";
const std::string kOurClsidUtf8 = "{415AD8ED-7A45-4F4F-AC69-043830EBC174}";
const wchar_t* kFxBase = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d}";
const wchar_t* kProcModes = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b}";
const wchar_t* kDisableEnh = L"{1da5d803-d492-4edd-8c23-e0c0ffee7f0e}";
const wchar_t* kDefaultMode = L"{C18E2F7E-933D-4965-B7D1-1EEF228D2AF3}";
const wchar_t* kNullGuid = L"{00000000-0000-0000-0000-000000000000}";

const wchar_t* kMmBase =
    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio";
const wchar_t* kChildApoRoot = L"SOFTWARE\\AuraDSP\\Child APOs";
const wchar_t* kTestEnvKey =
    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Audio";
const wchar_t* kTestEnvVal = L"DisableProtectedAudioDG";

const wchar_t* kSentinelNoKey = L"!KEY";
const wchar_t* kSentinelNoValue = L"!VALUE";

std::vector<std::wstring> SlotKeys() {
    const std::wstring fx = kFxBase;
    return {
        fx + L",0",   // PKEY_FX_Association
        fx + L",1",   // LFX
        fx + L",2",   // GFX
        fx + L",5",   // SFX
        fx + L",6",   // MFX
        fx + L",7",   // EFX
        fx + L",13",  // Composite Multi-SFX (Win10 1803+)
        fx + L",14",  // Composite Multi-MFX
        fx + L",15",  // Composite Multi-EFX
        std::wstring(kDisableEnh) + L",5",
        std::wstring(kProcModes) + L",5",
        std::wstring(kProcModes) + L",6",
        std::wstring(kProcModes) + L",7",
    };
}

// ---------------------------------------------------------------------------
// 字符串转换 / 工具
// ---------------------------------------------------------------------------

// NOTE (D3): length-explicit variant -- converts exactly w.size() chars and keeps embedded NULs; deliberately NOT the NUL-terminated semantics of windows-drivers/common/TextConvert.h. Do not unify.
std::string WideToUtf8(const std::wstring& w) {
    if (w.empty()) return {};
    const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(),
                                      static_cast<int>(w.size()), nullptr, 0,
                                      nullptr, nullptr);
    std::string s(static_cast<size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                        s.data(), n, nullptr, nullptr);
    return s;
}

std::wstring Utf8ToWide(const std::string& s) {
    if (s.empty()) return {};
    const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                      static_cast<int>(s.size()), nullptr, 0);
    std::wstring w(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                        w.data(), n);
    return w;
}

std::wstring ToLowerW(std::wstring s) {
    for (auto& c : s) c = static_cast<wchar_t>(towlower(c));
    return s;
}

std::string ToLowerA(std::string s) {
    for (auto& c : s) c = static_cast<char>(tolower(static_cast<unsigned char>(c)));
    return s;
}

bool ContainsCi(const std::wstring& hay, const std::wstring& needle) {
    if (needle.empty()) return true;
    return ToLowerW(hay).find(ToLowerW(needle)) != std::wstring::npos;
}

// 与 Python re 搜索 GUID 模式等价：找首个 {8-4-4-4-12 hex} 子串。
std::wstring ShortGuid(const std::wstring& longId) {
    auto isHex = [](wchar_t c) {
        return (c >= L'0' && c <= L'9') || (c >= L'a' && c <= L'f') ||
               (c >= L'A' && c <= L'F');
    };
    for (size_t i = 0; i + 38 <= longId.size(); ++i) {
        if (longId[i] != L'{') continue;
        const size_t segLens[5] = {8, 4, 4, 4, 12};
        size_t p = i + 1;
        bool ok = true;
        for (int seg = 0; seg < 5 && ok; ++seg) {
            for (size_t j = 0; j < segLens[seg]; ++j, ++p) {
                if (p >= longId.size() || !isHex(longId[p])) {
                    ok = false;
                    break;
                }
            }
            if (seg < 4) {
                if (p >= longId.size() || longId[p] != L'-') ok = false;
                ++p;
            }
        }
        if (ok && p < longId.size() && longId[p] == L'}') {
            return longId.substr(i, 38);
        }
    }
    return longId;
}

std::wstring NowStamp() {
    SYSTEMTIME st{};
    GetLocalTime(&st);
    wchar_t buf[32];
    swprintf(buf, 32, L"%04u%02u%02u_%02u%02u%02u", st.wYear, st.wMonth,
             st.wDay, st.wHour, st.wMinute, st.wSecond);
    return buf;
}

std::wstring ModuleDir() {
    wchar_t path[MAX_PATH * 4];
    const DWORD n = GetModuleFileNameW(nullptr, path, MAX_PATH * 4);
    std::wstring p(path, n);
    const size_t slash = p.find_last_of(L"\\/");
    return slash == std::wstring::npos ? L"." : p.substr(0, slash);
}

bool FileExists(const std::wstring& p) {
    const DWORD a = GetFileAttributesW(p.c_str());
    return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

bool DirExists(const std::wstring& p) {
    const DWORD a = GetFileAttributesW(p.c_str());
    return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY);
}

void MakeDirs(const std::wstring& p) {
    if (p.empty() || DirExists(p)) return;
    const size_t slash = p.find_last_of(L"\\/");
    if (slash != std::wstring::npos && slash > 2) MakeDirs(p.substr(0, slash));
    CreateDirectoryW(p.c_str(), nullptr);
}

// 备份目录：开发布局（exe 在 out/<Config>）→ out/apo-backups（对齐
// Python 版 OUT/apo-backups）；安装布局（exe 在 driver/）→ 同级
// apo-backups（对齐 Python 版回退 SCRIPT_DIR/apo-backups）。
std::wstring BackupDir() {
    const std::wstring dir = ModuleDir();
    const size_t slash = dir.find_last_of(L"\\/");
    if (slash != std::wstring::npos) {
        const std::wstring parent = dir.substr(0, slash);
        const std::wstring leaf = dir.substr(slash + 1);
        (void)leaf;
        const size_t pslash = parent.find_last_of(L"\\/");
        const std::wstring parentLeaf =
            pslash == std::wstring::npos ? parent : parent.substr(pslash + 1);
        if (ToLowerW(parentLeaf) == L"out") return parent + L"\\apo-backups";
    }
    return dir + L"\\apo-backups";
}

// AuraApo.dll 候选路径（exe 同级优先：安装布局与 out/<Config> 均命中）。
std::wstring FindDll() {
    const std::wstring dir = ModuleDir();
    const std::wstring cands[] = {
        dir + L"\\AuraApo.dll",
        dir + L"\\..\\AuraApo.dll",
        dir + L"\\bin\\AuraApo.dll",
        dir + L"\\..\\bin\\AuraApo.dll",
    };
    for (const auto& c : cands) {
        if (FileExists(c)) return c;
    }
    return cands[0];
}

// 管理员判定（等价 Python 版 IsUserAnAdmin；用 CheckTokenMembership
// 避免引入 shlobj 头依赖）。
bool IsAdmin() {
    SID_IDENTIFIER_AUTHORITY ntAuth = SECURITY_NT_AUTHORITY;
    PSID sid = nullptr;
    BOOL member = FALSE;
    if (AllocateAndInitializeSid(&ntAuth, 2, SECURITY_BUILTIN_DOMAIN_RID,
                                 DOMAIN_ALIAS_RID_ADMINS, 0, 0, 0, 0, 0, 0,
                                 &sid)) {
        CheckTokenMembership(nullptr, sid, &member);
        FreeSid(sid);
    }
    return member != FALSE;
}

bool IsWin7OrEarlier() {
    OSVERSIONINFOW vi{};
    vi.dwOSVersionInfoSize = sizeof(vi);
    // GetVersionEx 已弃用但对本判断足够且无清单依赖问题；失败按新系统处理。
#pragma warning(push)
#pragma warning(disable : 4996)
    if (GetVersionExW(&vi) == FALSE) return false;
#pragma warning(pop)
    return vi.dwMajorVersion < 6 ||
           (vi.dwMajorVersion == 6 && vi.dwMinorVersion <= 1);
}

// ---------------------------------------------------------------------------
// 极简 JSON（值模型 + 序列化 + 解析；仅覆盖本工具读写所需子集）
// ---------------------------------------------------------------------------

struct Json {
    enum class Type { Null, Bool, Num, Str, Arr, Obj };
    Type type = Type::Null;
    bool boolean = false;
    double num = 0;
    std::string str;
    std::vector<Json> arr;
    // 对象成员走 shared_ptr 装箱：vector<pair<string,Json>> 直接作
    // 成员会形成析构递归实例化环，部分 STL（libstdc++）直接拒绝；
    // 装箱后成员表在 Json 完整后才实例化，全实现可移植。
    struct ObjData;
    std::shared_ptr<ObjData> objData;
    using Member = std::pair<std::string, Json>;
    using MemberList = std::vector<Member>;
    const MemberList& ObjMembers() const;
    void AddMember(std::string key, Json value);

    static Json Bool(bool b);
    static Json Num(double n);
    static Json Str(std::string s);
    static Json Arr(std::vector<Json> a);
    static Json Obj(MemberList o);
    const Json* Find(const std::string& key) const;
};

struct Json::ObjData {
    MemberList members;
};

inline const Json::MemberList& Json::ObjMembers() const {
    static const MemberList kEmpty;
    return objData ? objData->members : kEmpty;
}
inline void Json::AddMember(std::string key, Json value) {
    if (!objData) objData = std::make_shared<ObjData>();
    objData->members.emplace_back(std::move(key), std::move(value));
}

inline Json Json::Bool(bool b) {
    Json j;
    j.type = Type::Bool;
    j.boolean = b;
    return j;
}
inline Json Json::Num(double n) {
    Json j;
    j.type = Type::Num;
    j.num = n;
    return j;
}
inline Json Json::Str(std::string s) {
    Json j;
    j.type = Type::Str;
    j.str = std::move(s);
    return j;
}
inline Json Json::Arr(std::vector<Json> a) {
    Json j;
    j.type = Type::Arr;
    j.arr = std::move(a);
    return j;
}
inline Json Json::Obj(MemberList o) {
    Json j;
    j.type = Type::Obj;
    j.objData = std::make_shared<ObjData>();
    j.objData->members = std::move(o);
    return j;
}
inline const Json* Json::Find(const std::string& key) const {
    if (type != Type::Obj) return nullptr;
    for (const auto& [k, v] : ObjMembers()) {
        if (k == key) return &v;
    }
    return nullptr;
}

std::string JsonEscape(const std::string& s) {
    std::string o;
    for (const unsigned char c : s) {
        switch (c) {
            case '"': o += "\\\""; break;
            case '\\': o += "\\\\"; break;
            case '\n': o += "\\n"; break;
            case '\r': o += "\\r"; break;
            case '\t': o += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    snprintf(buf, 8, "\\u%04x", c);
                    o += buf;
                } else {
                    o += static_cast<char>(c);
                }
        }
    }
    return o;
}

void JsonWrite(const Json& j, std::string& out) {
    switch (j.type) {
        case Json::Type::Null:
            out += "null";
            break;
        case Json::Type::Bool:
            out += j.boolean ? "true" : "false";
            break;
        case Json::Type::Num: {
            // 整数语义优先（DWORD/计数），与 Python json 对 int 的输出一致。
            if (j.num == static_cast<double>(static_cast<long long>(j.num))) {
                out += std::to_string(static_cast<long long>(j.num));
            } else {
                char buf[32];
                snprintf(buf, 32, "%g", j.num);
                out += buf;
            }
            break;
        }
        case Json::Type::Str:
            out += '"';
            out += JsonEscape(j.str);
            out += '"';
            break;
        case Json::Type::Arr: {
            out += '[';
            bool first = true;
            for (const auto& e : j.arr) {
                if (!first) out += ',';
                first = false;
                JsonWrite(e, out);
            }
            out += ']';
            break;
        }
        case Json::Type::Obj: {
            out += '{';
            bool first = true;
            for (const auto& [k, v] : j.ObjMembers()) {
                if (!first) out += ',';
                first = false;
                out += '"';
                out += JsonEscape(k);
                out += "\":";
                JsonWrite(v, out);
            }
            out += '}';
            break;
        }
    }
}

std::string JsonString(const Json& j) {
    std::string s;
    JsonWrite(j, s);
    return s;
}

struct JsonParser {
    const char* p;
    const char* end;

    void SkipWs() {
        while (p < end && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r'))
            ++p;
    }
    bool Consume(char c) {
        SkipWs();
        if (p < end && *p == c) {
            ++p;
            return true;
        }
        return false;
    }
    bool ParseValue(Json& out) {
        SkipWs();
        if (p >= end) return false;
        switch (*p) {
            case '{': {
                ++p;
                out = Json::Obj({});
                if (Consume('}')) return true;
                while (true) {
                    Json key;
                    if (!ParseValue(key) || key.type != Json::Type::Str)
                        return false;
                    if (!Consume(':')) return false;
                    Json val;
                    if (!ParseValue(val)) return false;
                    out.AddMember(key.str, std::move(val));
                    if (Consume('}')) return true;
                    if (!Consume(',')) return false;
                }
            }
            case '[': {
                ++p;
                out = Json::Arr({});
                if (Consume(']')) return true;
                while (true) {
                    Json val;
                    if (!ParseValue(val)) return false;
                    out.arr.push_back(std::move(val));
                    if (Consume(']')) return true;
                    if (!Consume(',')) return false;
                }
            }
            case '"': {
                ++p;
                std::string s;
                while (p < end && *p != '"') {
                    if (*p == '\\' && p + 1 < end) {
                        ++p;
                        switch (*p) {
                            case 'n': s += '\n'; break;
                            case 't': s += '\t'; break;
                            case 'r': s += '\r'; break;
                            case 'u': {
                                if (p + 4 >= end) return false;
                                unsigned cp = 0;
                                for (int i = 1; i <= 4; ++i) {
                                    cp <<= 4;
                                    const char h = p[i];
                                    cp += (h >= '0' && h <= '9')
                                              ? static_cast<unsigned>(h - '0')
                                          : (h >= 'a' && h <= 'f')
                                              ? static_cast<unsigned>(h - 'a' + 10)
                                              : static_cast<unsigned>(h - 'A' + 10);
                                }
                                p += 4;
                                // 仅 BMP 基础处理（磁盘快照键值均为 ASCII/中文；
                                // 中文以原始 UTF-8 字节写入，不经 \u 转义）。
                                if (cp < 0x80) {
                                    s += static_cast<char>(cp);
                                } else if (cp < 0x800) {
                                    s += static_cast<char>(0xC0 | (cp >> 6));
                                    s += static_cast<char>(0x80 | (cp & 0x3F));
                                } else {
                                    s += static_cast<char>(0xE0 | (cp >> 12));
                                    s += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
                                    s += static_cast<char>(0x80 | (cp & 0x3F));
                                }
                                break;
                            }
                            default: s += *p; break;
                        }
                        ++p;
                    } else {
                        s += *p;
                        ++p;
                    }
                }
                if (p >= end) return false;
                ++p;
                out = Json::Str(std::move(s));
                return true;
            }
            case 't':
                if (end - p >= 4 && memcmp(p, "true", 4) == 0) {
                    p += 4;
                    out = Json::Bool(true);
                    return true;
                }
                return false;
            case 'f':
                if (end - p >= 5 && memcmp(p, "false", 5) == 0) {
                    p += 5;
                    out = Json::Bool(false);
                    return true;
                }
                return false;
            case 'n':
                if (end - p >= 4 && memcmp(p, "null", 4) == 0) {
                    p += 4;
                    out = Json{};
                    return true;
                }
                return false;
            default: {
                const char* start = p;
                while (p < end && (isdigit(static_cast<unsigned char>(*p)) ||
                                   *p == '-' || *p == '+' || *p == '.' ||
                                   *p == 'e' || *p == 'E'))
                    ++p;
                if (p == start) return false;
                out = Json::Num(strtod(start, nullptr));
                return true;
            }
        }
    }
};

bool JsonParse(const std::string& text, Json& out) {
    JsonParser parser{text.data(), text.data() + text.size()};
    return parser.ParseValue(out);
}

bool ReadFileUtf8(const std::wstring& path, std::string& out) {
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                           nullptr, OPEN_EXISTING, 0, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(h, &size) || size.QuadPart > (1 << 24)) {
        CloseHandle(h);
        return false;
    }
    out.resize(static_cast<size_t>(size.QuadPart));
    DWORD read = 0;
    const BOOL ok = ReadFile(h, out.data(), static_cast<DWORD>(out.size()),
                             &read, nullptr);
    CloseHandle(h);
    if (!ok) return false;
    out.resize(read);
    // 容忍 UTF-8 BOM（Python 版 json.load 对带 BOM 文件同样失败，此处更宽容）。
    if (out.size() >= 3 && out[0] == '\xEF' && out[1] == '\xBB' &&
        out[2] == '\xBF') {
        out.erase(0, 3);
    }
    return true;
}

bool WriteFileUtf8(const std::wstring& path, const std::string& data) {
    HANDLE h = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                           CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    DWORD written = 0;
    const BOOL ok = WriteFile(h, data.data(), static_cast<DWORD>(data.size()),
                              &written, nullptr);
    CloseHandle(h);
    return ok != FALSE;
}

// ---------------------------------------------------------------------------
// 注册表层（RegValue 值模型 + 读写枚举）
// ---------------------------------------------------------------------------

struct RegValue {
    DWORD type = REG_NONE;
    std::wstring sz;                 // REG_SZ / REG_EXPAND_SZ
    std::vector<std::wstring> multi; // REG_MULTI_SZ
    DWORD dword = 0;                 // REG_DWORD
    std::vector<BYTE> raw;           // 其它类型原样保存（写回保真）

    bool IsSentinel() const {
        return type == REG_SZ && (sz == kSentinelNoKey || sz == kSentinelNoValue);
    }
    Json ToJson() const {
        switch (type) {
            case REG_SZ:
                return Json::Str(WideToUtf8(sz));
            case REG_EXPAND_SZ:
                // WIN-34：类型保真，展开串不得降格 REG_SZ 还原。
                return Json::Obj({{"__expand_sz", Json::Str(WideToUtf8(sz))}});
            case REG_MULTI_SZ: {
                std::vector<Json> a;
                for (const auto& s : multi) a.push_back(Json::Str(WideToUtf8(s)));
                return Json::Arr(std::move(a));
            }
            case REG_DWORD:
                return Json::Num(static_cast<double>(dword));
            default: {
                // WIN-34：raw/其它类型 hex 保真，不再丢成空串。
                static const char* kHex = "0123456789abcdef";
                std::string hex;
                hex.reserve(raw.size() * 2);
                for (BYTE b : raw) {
                    hex += kHex[b >> 4];
                    hex += kHex[b & 0xF];
                }
                return Json::Obj(
                    {{"__raw_type", Json::Num(static_cast<double>(type))},
                     {"__raw_hex", Json::Str(hex)}});
            }
        }
    }
    // 从磁盘 JSON 快照还原（Python 版 restore 的类型推断：list→MULTI_SZ，
    // 其余→REG_SZ；数值在注册表快照路径不会出现于 JSON 槽位）。
    static RegValue FromJson(const Json& j) {
        RegValue v;
        if (j.type == Json::Type::Obj) {
            if (const Json* e = j.Find("__expand_sz")) {
                v.type = REG_EXPAND_SZ;
                v.sz = Utf8ToWide(e->str);
                return v;
            }
            if (const Json* t = j.Find("__raw_type")) {
                v.type = static_cast<DWORD>(t->num);
                const Json* hx = j.Find("__raw_hex");
                const std::string hex = hx ? hx->str : "";
                auto nib = [](char c) -> int {
                    if (c >= '0' && c <= '9') return c - '0';
                    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
                    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
                    return -1;
                };
                for (size_t i = 0; i + 1 < hex.size(); i += 2) {
                    const int hi = nib(hex[i]), lo = nib(hex[i + 1]);
                    if (hi < 0 || lo < 0) break;
                    v.raw.push_back(static_cast<BYTE>((hi << 4) | lo));
                }
                return v;
            }
        }
        if (j.type == Json::Type::Arr) {
            v.type = REG_MULTI_SZ;
            for (const auto& e : j.arr) {
                if (e.type == Json::Type::Str) v.multi.push_back(Utf8ToWide(e.str));
            }
        } else if (j.type == Json::Type::Num) {
            v.type = REG_DWORD;
            v.dword = static_cast<DWORD>(j.num);
        } else if (j.type == Json::Type::Str) {
            v.type = REG_SZ;
            v.sz = Utf8ToWide(j.str);
        } else {
            v.type = REG_SZ;
            v.sz = L"";
        }
        return v;
    }
};

// 读单个值；键或值不存在返回 nullopt（对齐 Python reg_read 的 (None,None)）。
std::optional<RegValue> RegRead(HKEY root, const std::wstring& sub,
                                const std::wstring& name) {
    HKEY k = nullptr;
    if (RegOpenKeyExW(root, sub.c_str(), 0, KEY_QUERY_VALUE, &k) != ERROR_SUCCESS)
        return std::nullopt;
    DWORD type = 0;
    DWORD cb = 0;
    LONG r = RegQueryValueExW(k, name.c_str(), nullptr, &type, nullptr, &cb);
    if (r != ERROR_SUCCESS) {
        RegCloseKey(k);
        return std::nullopt;
    }
    std::vector<BYTE> data(cb ? cb : 1);
    r = RegQueryValueExW(k, name.c_str(), nullptr, &type, data.data(), &cb);
    RegCloseKey(k);
    if (r != ERROR_SUCCESS) return std::nullopt;
    RegValue v;
    v.type = type;
    switch (type) {
        case REG_SZ:
        case REG_EXPAND_SZ: {
            if (cb >= sizeof(wchar_t)) {
                const size_t chars = cb / sizeof(wchar_t);
                v.sz.assign(reinterpret_cast<const wchar_t*>(data.data()), chars);
                while (!v.sz.empty() && v.sz.back() == L'\0') v.sz.pop_back();
            }
            break;
        }
        case REG_MULTI_SZ: {
            const wchar_t* cur =
                reinterpret_cast<const wchar_t*>(data.data());
            const wchar_t* const last = cur + cb / sizeof(wchar_t);
            while (cur < last && *cur != L'\0') {
                // WIN-36：剩余长度内有界扫描，填满无 NUL 不越界读。
                const wchar_t* end = cur;
                while (end < last && *end != L'\0') ++end;
                v.multi.emplace_back(cur, end);
                cur = end + 1;
            }
            break;
        }
        case REG_DWORD:
            if (cb >= sizeof(DWORD))
                memcpy(&v.dword, data.data(), sizeof(DWORD));
            break;
        default:
            v.raw.assign(data.begin(), data.begin() + cb);
            break;
    }
    return v;
}

bool RegWrite(HKEY root, const std::wstring& sub, const std::wstring& name,
              const RegValue& v) {
    HKEY k = nullptr;
    if (RegCreateKeyExW(root, sub.c_str(), 0, nullptr, 0, KEY_SET_VALUE,
                        nullptr, &k, nullptr) != ERROR_SUCCESS)
        return false;
    LONG r;
    switch (v.type) {
        case REG_SZ:
        case REG_EXPAND_SZ: {
            const DWORD cb = static_cast<DWORD>((v.sz.size() + 1) * sizeof(wchar_t));
            r = RegSetValueExW(k, name.c_str(), 0, v.type,
                               reinterpret_cast<const BYTE*>(v.sz.c_str()), cb);
            break;
        }
        case REG_MULTI_SZ: {
            std::vector<wchar_t> buf;
            for (const auto& s : v.multi) {
                buf.insert(buf.end(), s.begin(), s.end());
                buf.push_back(L'\0');
            }
            buf.push_back(L'\0');
            r = RegSetValueExW(k, name.c_str(), 0, REG_MULTI_SZ,
                               reinterpret_cast<const BYTE*>(buf.data()),
                               static_cast<DWORD>(buf.size() * sizeof(wchar_t)));
            break;
        }
        case REG_DWORD: {
            r = RegSetValueExW(k, name.c_str(), 0, REG_DWORD,
                               reinterpret_cast<const BYTE*>(&v.dword),
                               sizeof(DWORD));
            break;
        }
        default: {
            r = RegSetValueExW(k, name.c_str(), 0, v.type, v.raw.data(),
                               static_cast<DWORD>(v.raw.size()));
            break;
        }
    }
    RegCloseKey(k);
    return r == ERROR_SUCCESS;
}

RegValue RegSz(const std::wstring& s) {
    RegValue v;
    v.type = REG_SZ;
    v.sz = s;
    return v;
}
RegValue RegDword(DWORD d) {
    RegValue v;
    v.type = REG_DWORD;
    v.dword = d;
    return v;
}
RegValue RegMulti(std::vector<std::wstring> m) {
    RegValue v;
    v.type = REG_MULTI_SZ;
    v.multi = std::move(m);
    return v;
}

// 枚举一键下全部值（顺序 = 注册表枚举序，对齐 winreg.EnumValue）。
std::vector<std::pair<std::wstring, RegValue>> RegEnumValues(
    HKEY root, const std::wstring& sub) {
    std::vector<std::pair<std::wstring, RegValue>> out;
    HKEY k = nullptr;
    if (RegOpenKeyExW(root, sub.c_str(), 0, KEY_QUERY_VALUE, &k) != ERROR_SUCCESS)
        return out;
    for (DWORD i = 0;; ++i) {
        wchar_t nameBuf[16384];
        DWORD nameCb = 16384;
        DWORD type = 0;
        DWORD cb = 0;
        LONG r = RegEnumValueW(k, i, nameBuf, &nameCb, nullptr, &type, nullptr, &cb);
        if (r != ERROR_SUCCESS) break;
        std::vector<BYTE> data(cb ? cb : 1);
        DWORD cb2 = cb;
        DWORD nameCb2 = 16384;
        r = RegEnumValueW(k, i, nameBuf, &nameCb2, nullptr, &type, data.data(), &cb2);
        if (r != ERROR_SUCCESS) continue;
        nameCb = nameCb2;
        RegValue v;
        v.type = type;
        switch (type) {
            case REG_SZ:
            case REG_EXPAND_SZ: {
                if (cb2 >= sizeof(wchar_t)) {
                    v.sz.assign(reinterpret_cast<const wchar_t*>(data.data()),
                                cb2 / sizeof(wchar_t));
                    while (!v.sz.empty() && v.sz.back() == L'\0') v.sz.pop_back();
                }
                break;
            }
            case REG_MULTI_SZ: {
                const wchar_t* cur = reinterpret_cast<const wchar_t*>(data.data());
                const wchar_t* const last = cur + cb2 / sizeof(wchar_t);
                while (cur < last && *cur != L'\0') {
                    const std::wstring s(cur);
                    v.multi.push_back(s);
                    cur += s.size() + 1;
                }
                break;
            }
            case REG_DWORD:
                if (cb2 >= sizeof(DWORD)) memcpy(&v.dword, data.data(), sizeof(DWORD));
                break;
            default:
                v.raw.assign(data.begin(), data.begin() + cb2);
                break;
        }
        out.emplace_back(std::wstring(nameBuf, nameCb), std::move(v));
    }
    RegCloseKey(k);
    return out;
}

std::vector<std::wstring> RegEnumSubkeys(HKEY root, const std::wstring& sub) {
    std::vector<std::wstring> out;
    HKEY k = nullptr;
    if (RegOpenKeyExW(root, sub.c_str(), 0, KEY_ENUMERATE_SUB_KEYS, &k) !=
        ERROR_SUCCESS)
        return out;
    for (DWORD i = 0;; ++i) {
        wchar_t nameBuf[256];
        DWORD cb = 256;
        if (RegEnumKeyExW(k, i, nameBuf, &cb, nullptr, nullptr, nullptr,
                          nullptr) != ERROR_SUCCESS)
            break;
        out.emplace_back(nameBuf, cb);
    }
    RegCloseKey(k);
    return out;
}

bool RegKeyExists(HKEY root, const std::wstring& sub) {
    HKEY k = nullptr;
    if (RegOpenKeyExW(root, sub.c_str(), 0, KEY_QUERY_VALUE, &k) != ERROR_SUCCESS)
        return false;
    RegCloseKey(k);
    return true;
}

// ---------------------------------------------------------------------------
// 子进程（sc.exe / reg.exe / regsvr32；对齐 Python sh()）
// ---------------------------------------------------------------------------

// OS 内部版本号（注册表真值，避 GetVersionEx 的清单谎报）：
// Win7=7601 / Win8=9200 / Win8.1=9600 / Win10>=10240 / Win11>=22000。
int OsBuildNumber() {
    const auto v = RegRead(HKEY_LOCAL_MACHINE,
                           L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
                           L"CurrentBuildNumber");
    if (v && v->type == REG_SZ) {
        try {
            return std::stoi(v->sz);
        } catch (...) {
            return 0;
        }
    }
    return 0;
}

struct ProcResult {
    int exitCode = -1;
    std::string stdOut;  // UTF-8（子进程输出按本地代码页解码后转码）
};

std::wstring QuoteArg(const std::wstring& a) {
    // 标准 Windows 命令行引用（细审 R-C L-4）：旧实现只给
    // 引号加反斜杠，参数尾随反斜杠会把闭合引号转义掉、反
    // 斜杠序列也不翻倍。规则：引号前的反斜杠串翻倍再加一
    // 条转义引号；结尾反斜杠串翻倍；空参数输出 ""（旧
    // 实现会让空参数在拼接后消失）。
    if (!a.empty() && a.find_first_of(L" \t\"") == std::wstring::npos)
        return a;
    std::wstring q = L"\"";
    size_t backslashes = 0;
    for (const wchar_t c : a) {
        if (c == L'\\') {
            backslashes++;
            continue;
        }
        if (c == L'"') {
            q.append(backslashes * 2 + 1, L'\\');
            q += L'"';
        } else {
            q.append(backslashes, L'\\');
            q += c;
        }
        backslashes = 0;
    }
    q.append(backslashes * 2, L'\\');
    q += L'"';
    return q;
}

ProcResult RunCmd(const std::vector<std::wstring>& args, int timeoutSec = 120) {
    ProcResult res;
    if (args.empty()) return res;
    std::wstring cmdline;
    for (size_t i = 0; i < args.size(); ++i) {
        if (i) cmdline += L' ';
        cmdline += QuoteArg(args[i]);
    }
    SECURITY_ATTRIBUTES sa{};
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;
    HANDLE readPipe = nullptr, writePipe = nullptr;
    if (!CreatePipe(&readPipe, &writePipe, &sa, 0)) return res;
    SetHandleInformation(readPipe, HANDLE_FLAG_INHERIT, 0);
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdOutput = writePipe;
    si.hStdError = writePipe;
    si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
    HANDLE nulIn = nullptr;
    if (si.hStdInput == nullptr ||
        si.hStdInput == INVALID_HANDLE_VALUE) {
        nulIn = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ, &sa,
                            OPEN_EXISTING, 0, nullptr);
        si.hStdInput = nulIn;
    }
    PROCESS_INFORMATION pi{};
    std::vector<wchar_t> cmd(cmdline.begin(), cmdline.end());
    cmd.push_back(L'\0');
    if (!CreateProcessW(nullptr, cmd.data(), nullptr, nullptr, TRUE, 0, nullptr,
                        nullptr, &si, &pi)) {
        CloseHandle(readPipe);
        CloseHandle(writePipe);
        if (nulIn) CloseHandle(nulIn);
        return res;
    }
    if (nulIn) CloseHandle(nulIn);
    CloseHandle(writePipe);
    std::string raw;
    // 边等边排空管道，避免子进程输出填满管道缓冲死锁。
    const DWORD waitMs = timeoutSec > 0 ? timeoutSec * 1000u : INFINITE;
    const ULONGLONG deadlineMs = GetTickCount64() + waitMs;
    while (true) {
        DWORD avail = 0;
        while (PeekNamedPipe(readPipe, nullptr, 0, nullptr, &avail, nullptr) &&
               avail > 0) {
            std::vector<char> buf(avail);
            DWORD got = 0;
            if (!ReadFile(readPipe, buf.data(), avail, &got, nullptr) || got == 0)
                break;
            raw.append(buf.data(), got);
        }
        const DWORD w = WaitForSingleObject(pi.hProcess, 50);
        if (w == WAIT_OBJECT_0) break;
        if (GetTickCount64() >= deadlineMs) {
            TerminateProcess(pi.hProcess, 1);
            WaitForSingleObject(pi.hProcess, 5000);
            break;
        }
    }
    CloseHandle(readPipe);
    DWORD code = 0;
    GetExitCodeProcess(pi.hProcess, &code);
    res.exitCode = static_cast<int>(code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    // 子进程（sc/reg）输出为系统代码页，转 UTF-8 供 SERVICE_NAME 解析。
    if (!raw.empty()) {
        const int n = MultiByteToWideChar(CP_ACP, 0, raw.data(),
                                          static_cast<int>(raw.size()), nullptr, 0);
        std::wstring w(static_cast<size_t>(n), L'\0');
        MultiByteToWideChar(CP_ACP, 0, raw.data(), static_cast<int>(raw.size()),
                            w.data(), n);
        res.stdOut = WideToUtf8(w);
    }
    return res;
}

// ---------------------------------------------------------------------------
// 心跳（Global\AuraAPO_Heartbeat，与 AuraHeartbeat.h 布局一致）
// ---------------------------------------------------------------------------

struct Heartbeat {
    bool seen = false;       // 至少读到一次合法快照
    bool alive = false;      // seq 在超时内推进
    uint32_t seq = 0;
    uint32_t sr = 0;
    uint64_t frames = 0;
    uint32_t nbs = 0;
    uint32_t pid = 0;
    uint32_t firstSeq = 0;
    uint64_t firstFrames = 0;
};

Heartbeat ReadHeartbeat(double timeoutSec) {
    Heartbeat hb;
    const ULONGLONG deadline = GetTickCount64() +
        static_cast<ULONGLONG>(timeoutSec * 1000.0);
    bool haveFirst = false;
    while (true) {
        HANDLE h = OpenFileMappingW(FILE_MAP_READ, FALSE,
                                    AURA_HEARTBEAT_MAP_NAME);
        if (h) {
            void* view = MapViewOfFile(h, FILE_MAP_READ, 0, 0,
                                       sizeof(AuraHeartbeat));
            if (view) {
                AuraHeartbeat snap{};
                memcpy(&snap, view, sizeof(snap));
                UnmapViewOfFile(view);
                if (snap.magic == AURA_HEARTBEAT_MAGIC &&
                    snap.version == AURA_HEARTBEAT_VERSION) {
                    if (!haveFirst) {
                        haveFirst = true;
                        hb.seen = true;
                        hb.firstSeq = snap.seq;
                        hb.firstFrames = snap.framesTotal;
                        hb.sr = snap.sampleRate;
                        hb.nbs = snap.lastNbs;
                        hb.pid = snap.pid;
                    } else if (snap.seq != hb.firstSeq &&
                               snap.framesTotal >= hb.firstFrames) {
                        hb.alive = true;
                        hb.seq = snap.seq;
                        hb.sr = snap.sampleRate;
                        hb.frames = snap.framesTotal;
                        hb.nbs = snap.lastNbs;
                        hb.pid = snap.pid;
                        CloseHandle(h);
                        return hb;
                    }
                }
            }
            CloseHandle(h);
        }
        if (GetTickCount64() >= deadline) break;
        Sleep(300);
    }
    if (hb.seen) {
        // 见过但未推进（细审 R-C L-3）：alive 按口径为真，
        // 但 seq/frames 此前恒 0、误导排障（APO 已加载但无
        // 音频流时正属此态）——回填首快照实测值。
        hb.alive = true;
        hb.seq = hb.firstSeq;
        hb.frames = hb.firstFrames;
    }
    return hb;
}

Json HeartbeatJson(const Heartbeat& hb, bool forStatus) {
    if (hb.alive) {
        return Json::Obj({
            {"alive", Json::Bool(true)},
            {"seq", Json::Num(hb.seq)},
            {"frames", Json::Num(static_cast<double>(hb.frames))},
            {"sr", Json::Num(hb.sr)},
            {"nbs", Json::Num(hb.nbs)},
            {"pid", Json::Num(hb.pid)},
        });
    }
    // Python 版未活时返回 {'alive': False, 'first': (seq, frames) | None}；
    // verify-heartbeat 直出该形状，status 内嵌同一形状。
    (void)forStatus;
    Json first = Json{};
    if (hb.seen) {
        first = Json::Arr({Json::Num(hb.firstSeq),
                           Json::Num(static_cast<double>(hb.firstFrames))});
    }
    return Json::Obj({
        {"alive", Json::Bool(false)},
        {"first", std::move(first)},
    });
}

// ---------------------------------------------------------------------------
// 端点枚举（auraapo_inspect 直调；对齐 Python find_endpoints 的过滤）
// ---------------------------------------------------------------------------

struct Endpoint {
    std::string id;         // UTF-8（含花括号 GUID）
    std::string direction;  // "render" / "capture"（ApoInspector 口径）
    std::wstring name;      // name 优先、friendlyName 兜底
    std::wstring rawName;
    std::wstring friendlyName;

    std::wstring DirectionTitle() const {
        std::wstring d = Utf8ToWide(direction);
        if (!d.empty()) d[0] = static_cast<wchar_t>(towupper(d[0]));
        return d;
    }
    std::wstring FxSub() const {
        return std::wstring(kMmBase) + L"\\" + DirectionTitle() + L"\\" +
               ShortGuid(Utf8ToWide(id)) + L"\\FxProperties";
    }
};

std::vector<Endpoint> FindEndpoints(const std::wstring& substr) {
    const ApoInspect r = ApoInspectRun();
    std::vector<Endpoint> out;
    for (const auto& e : r.endpoints) {
        Endpoint ep;
        ep.id = e.id;
        ep.direction = e.direction;
        ep.rawName = Utf8ToWide(e.name);
        ep.friendlyName = Utf8ToWide(e.friendlyName);
        ep.name = !ep.rawName.empty() ? ep.rawName : ep.friendlyName;
        if (!substr.empty()) {
            if (!ContainsCi(ep.rawName, substr) &&
                !ContainsCi(ep.friendlyName, substr) &&
                !ContainsCi(Utf8ToWide(e.id), substr)) {
                continue;
            }
        }
        out.push_back(std::move(ep));
    }
    return out;
}

// 注册路径真值：InprocServer32 默认值指向的 DLL 路径。
std::optional<std::wstring> RegisteredDllPath() {
    auto v = RegRead(HKEY_CLASSES_ROOT,
                     std::wstring(L"CLSID\\") + kOurClsid +
                         L"\\InprocServer32",
                     L"");
    if (!v || v->type != REG_SZ || v->sz.empty()) return std::nullopt;
    return v->sz;
}

// 路径规范化比较（去包裹引号 + 绝对化 + 大小写不敏感）。
bool SameDllPath(const std::wstring& a, const std::wstring& b) {
    auto norm = [](std::wstring p) {
        if (p.size() >= 2 && p.front() == L'"' && p.back() == L'"')
            p = p.substr(1, p.size() - 2);
        wchar_t buf[MAX_PATH];
        const DWORD n = GetFullPathNameW(p.c_str(), MAX_PATH, buf, nullptr);
        if (n > 0 && n < MAX_PATH) p.assign(buf, n);
        return ToLowerW(p);
    };
    return norm(a) == norm(b);
}

// COM 注册「现行」判定：注册项齐全，且 InprocServer32 指向随包
// DLL。只查存在性会让旧版残留注册永久蒙混——vm-win10 第八轮
// 项 2 实证定罪（2026-11-11）：注册指向 System32 里的 v1 透传
// 副本（178,688 B），audiodg 按注册路径加载旧 DLL，引擎宿主
// 永不启动、telemetry 块永不出现，面板却恒显「已就绪」。
bool ComRegistrationCurrent() {
    auto hasApo = RegRead(HKEY_CLASSES_ROOT,
                          std::wstring(L"AudioEngine\\"
                                       L"AudioProcessingObjects\\") +
                              kOurClsid,
                          L"FriendlyName");
    auto reg = RegisteredDllPath();
    if (!hasApo || !reg) return false;
    const std::wstring dll = FindDll();
    return FileExists(dll) && SameDllPath(*reg, dll);
}

// COM 注册就绪检查：未注册或注册指向旧路径时，用随包 DLL 重新
// 注册并复核（自愈旧版残留注册）。
bool EnsureComRegistered() {
    if (ComRegistrationCurrent()) return true;
    const std::wstring dll = FindDll();
    if (FileExists(dll)) {
        RunCmd({L"regsvr32", L"/s", dll});
        return ComRegistrationCurrent();
    }
    return false;
}

// 已挂载端点（HKLM\SOFTWARE\AuraDSP\Child APOs 子键全量）。
struct InstalledEndpoint {
    std::wstring shortGuid;
    std::vector<std::pair<std::wstring, RegValue>> values;
    const RegValue* Get(const std::wstring& name) const {
        for (const auto& [n, v] : values) {
            if (n == name) return &v;
        }
        return nullptr;
    }
    std::wstring GetSz(const std::wstring& name) const {
        const RegValue* v = Get(name);
        return (v && v->type == REG_SZ) ? v->sz : L"";
    }
};

std::vector<InstalledEndpoint> GetInstalledChildApos() {
    std::vector<InstalledEndpoint> out;
    for (const auto& guid : RegEnumSubkeys(HKEY_LOCAL_MACHINE, kChildApoRoot)) {
        InstalledEndpoint ep;
        ep.shortGuid = guid;
        ep.values = RegEnumValues(
            HKEY_LOCAL_MACHINE, std::wstring(kChildApoRoot) + L"\\" + guid);
        out.push_back(std::move(ep));
    }
    return out;
}

// ---------------------------------------------------------------------------
// 第九轮（2026-11-11）：挂载真值与 FX 安全写。定罪背景：卸载/计数/
// doctor 旧实现只枚举上方台账（Child APOs），台账记录一旦缺失便
// 集体失明——FxProperties 里三槽残留我方 CLSID 却报「未发现任何
// 挂载端点」，残留再被 testenv 关闭放大为音频图构建失败、整机
// 无声（vm-win10 实证）。自本轮起：存在性一律以 MMDevices 现值
// 扫描为准，台账只作快照数据源；基线快照防毒（我方 CLSID 不入
// 基线）；FX 写不开时走所有权接管退路且写后回读验证。
// ---------------------------------------------------------------------------

bool TakeOwnershipRepair(const std::wstring& fxSub);  // 定义在 doctor 段

// 读一个端点的 FX 槽位占用（与 CmdStatus 实时推断同一读法）。
apoplan::SlotOccupancy ReadOccupancy(const Endpoint& ep) {
    auto rd = [&](const wchar_t* suffix) {
        return RegRead(HKEY_LOCAL_MACHINE, ep.FxSub(),
                       std::wstring(kFxBase) + suffix);
    };
    auto szOf = [&](const wchar_t* suffix) {
        const auto v = rd(suffix);
        return (v && v->type == REG_SZ) ? v->sz : std::wstring();
    };
    auto multiOf = [&](const wchar_t* suffix) {
        const auto v = rd(suffix);
        if (v && v->type == REG_MULTI_SZ) return v->multi;
        if (v && v->type == REG_SZ && !v->sz.empty())
            return std::vector<std::wstring>{v->sz};
        return std::vector<std::wstring>{};
    };
    apoplan::SlotOccupancy occ;
    occ.lfx = szOf(L",1");
    occ.gfx = szOf(L",2");
    occ.sfx = szOf(L",5");
    occ.mfx = szOf(L",6");
    occ.efx = szOf(L",7");
    occ.compSfx = multiOf(L",13");
    occ.compMfx = multiOf(L",14");
    occ.compEfx = multiOf(L",15");
    return occ;
}

struct LiveAttached {
    Endpoint ep;
    std::wstring shortGuid;
    apoplan::InferredState inf;
};

// 现值扫描：任一槽位含我方 CLSID 的端点即「已挂载」（真值）。
std::vector<LiveAttached> ScanLiveAttached() {
    std::vector<LiveAttached> out;
    for (const auto& ep : FindEndpoints(L"")) {
        auto inf = apoplan::InferInstallState(ReadOccupancy(ep), kOurClsid);
        if (inf.oursAnywhere) {
            out.push_back(
                LiveAttached{ep, ShortGuid(Utf8ToWide(ep.id)), inf});
        }
    }
    return out;
}

// 回读验证：FX 任一受管槽位仍含我方 CLSID → true。
bool FxContainsOurs(const std::wstring& fxSub) {
    for (const auto& kn : SlotKeys()) {
        const auto v = RegRead(HKEY_LOCAL_MACHINE, fxSub, kn);
        if (!v) continue;
        if (v->type == REG_SZ && apoplan::GuidEq(v->sz, kOurClsid))
            return true;
        if (v->type == REG_MULTI_SZ && apoplan::ListHas(v->multi, kOurClsid))
            return true;
    }
    return false;
}

// 基线防毒：我方 CLSID 出现在「原始值」里只可能是自家残留——
// 单槽等值 → 空 GUID 基线；复合列表 → 剔除我方（剔空 → 无值
// 哨兵）。返回值是否被改动经 changed 回传（可审计）。
RegValue SanitizeBaselineValue(const RegValue& v, bool* changed) {
    if (v.type == REG_SZ && apoplan::GuidEq(v.sz, kOurClsid)) {
        if (changed) *changed = true;
        return RegSz(kNullGuid);
    }
    if (v.type == REG_MULTI_SZ) {
        std::vector<std::wstring> clean;
        for (const auto& x : v.multi) {
            if (!apoplan::GuidEq(x, kOurClsid)) clean.push_back(x);
        }
        if (clean.size() != v.multi.size()) {
            if (changed) *changed = true;
            if (clean.empty()) return RegSz(kSentinelNoValue);
            return RegMulti(clean);
        }
    }
    return v;
}

// FX 键可写打开：直开失败且为拒绝访问时，接管所有权后重试
// 一次（FxProperties 的 ACL 连管理员直写都拒，doctor --fix 同
// 路径）；仍失败返回 nullptr，调用方如实报错。
// 第四十二轮扩展（2026-11-16 宾机定因）：Voicemeeter 类虚拟
// 端点根本没有 FxProperties 键，且其父端点键 ACL 不给管理员
// CreateSubKey——直创被拒、对不存在的键接管所有权也无从下
// 手（vm-win10 实证 fx_write_failed）。退路再进一层：接管
// **父端点键**（所有权归 Administrators + 授完全控制）后重试
// 创建。父键接管与既有 Fx 键接管同级，卸载按台账
// HadFxPropertiesKey=0 删除自建键，父键 ACL 变更保留（与
// doctor --fix 对 Fx 键的处理口径一致）。接管的 DACL 授予
// 按 TakeOwnershipRepair 的 r43 不变式与原 DACL 合并——原
// 服务 ACE 一律保留，保留的只是合并后的授予本身。
HKEY OpenFxKeyWritable(const std::wstring& fxSub) {
    LONG firstErr = ERROR_SUCCESS;
    auto tryCreate = [&]() -> HKEY {
        HKEY k = nullptr;
        const LONG r = RegCreateKeyExW(
            HKEY_LOCAL_MACHINE, fxSub.c_str(), 0, nullptr, 0,
            KEY_SET_VALUE | KEY_QUERY_VALUE, nullptr, &k, nullptr);
        if (r == ERROR_SUCCESS) return k;
        firstErr = r;
        return nullptr;
    };
    if (HKEY k = tryCreate()) return k;
    if (firstErr != ERROR_ACCESS_DENIED) return nullptr;
    // 第一层退路：键已存在但 ACL 拒绝（接管键本身）。
    if (TakeOwnershipRepair(fxSub)) {
        if (HKEY k = tryCreate()) return k;
    }
    // 第二层退路：键缺失且父键拒绝 CreateSubKey（接管父键）。
    const size_t slash = fxSub.find_last_of(L'\\');
    if (slash != std::wstring::npos) {
        const std::wstring parent = fxSub.substr(0, slash);
        if (TakeOwnershipRepair(parent)) {
            if (HKEY k = tryCreate()) return k;
        }
    }
    return nullptr;
}

// ---------------------------------------------------------------------------
// 音频服务重启（对齐 Python restart_audio：依赖倒序起停）
// ---------------------------------------------------------------------------

bool RestartAudio() {
    std::vector<std::wstring> deps;
    const ProcResult r = RunCmd({L"sc", L"enumdepend", L"Audiosrv"});
    const std::string out = r.stdOut;
    size_t pos = 0;
    while (pos < out.size()) {
        size_t eol = out.find('\n', pos);
        if (eol == std::string::npos) eol = out.size();
        std::string line = out.substr(pos, eol - pos);
        pos = eol + 1;
        const size_t b = line.find_first_not_of(" \t\r");
        if (b == std::string::npos) continue;
        line = line.substr(b);
        if (line.rfind("SERVICE_NAME:", 0) == 0) {
            std::string name = line.substr(strlen("SERVICE_NAME:"));
            const size_t nb = name.find_first_not_of(" \t");
            if (nb != std::string::npos) deps.push_back(Utf8ToWide(name.substr(nb)));
        }
    }
    for (const auto& svc : deps) RunCmd({L"sc", L"stop", svc}, 15);
    RunCmd({L"sc", L"stop", L"Audiosrv"}, 20);
    Sleep(1000);
    RunCmd({L"sc", L"stop", L"AudioEndpointBuilder"}, 20);
    Sleep(1000);
    ProcResult r1 = RunCmd({L"sc", L"start", L"AudioEndpointBuilder"}, 25);
    if (r1.exitCode != 0) {
        Sleep(2000);
        RunCmd({L"sc", L"start", L"AudioEndpointBuilder"}, 25);
    }
    Sleep(1000);
    ProcResult r2 = RunCmd({L"sc", L"start", L"Audiosrv"}, 25);
    if (r2.exitCode != 0) {
        Sleep(2000);
        r2 = RunCmd({L"sc", L"start", L"Audiosrv"}, 25);
    }
    Sleep(1000);
    for (const auto& svc : deps) RunCmd({L"sc", L"start", svc}, 15);
    return r2.exitCode == 0;
}

// ---------------------------------------------------------------------------
// 双层备份（对齐 Python backup_endpoint）
// ---------------------------------------------------------------------------

Json BackupEndpoint(const Endpoint& ep, const std::wstring& mode) {
    const std::wstring shortGuid = ShortGuid(Utf8ToWide(ep.id));
    const std::wstring fxSub = ep.FxSub();
    const std::wstring childSub = std::wstring(kChildApoRoot) + L"\\" + shortGuid;
    const std::wstring stamp = NowStamp();
    const std::wstring backupDir = BackupDir();
    MakeDirs(backupDir);

    const bool hadKey = RegKeyExists(HKEY_LOCAL_MACHINE, fxSub);
    std::vector<std::pair<std::wstring, RegValue>> snapshot;
    for (const auto& keyName : SlotKeys()) {
        if (!hadKey) {
            snapshot.emplace_back(keyName, RegSz(kSentinelNoKey));
            continue;
        }
        auto v = RegRead(HKEY_LOCAL_MACHINE, fxSub, keyName);
        if (v) {
            snapshot.emplace_back(keyName, std::move(*v));
        } else {
            snapshot.emplace_back(keyName, RegSz(kSentinelNoValue));
        }
    }
    // 基线防毒（第九轮）：端点在无台账状态下已残留我方 CLSID
    // 时（旧版/异源挂载未清），现值即「基线」会被毒化——日后
    // 还原把残留当原始值写回、永不可清。入快照前一律消毒，
    // 并以 baseline_sanitized 标记留痕（见 SanitizeBaselineValue）。
    bool baselineSanitized = false;
    for (auto& [kn, v] : snapshot) {
        if (v.IsSentinel()) continue;
        bool ch = false;
        v = SanitizeBaselineValue(v, &ch);
        baselineSanitized = baselineSanitized || ch;
    }

    // 1. 注册表 Child APOs 快照。两条纪律（细审 R-C H-1/L-5）：
    // 其一，已有快照时保留首份——重复 install 无条件覆写会把
    // 已被改写的当前值当「原始值」存入，卸载还原的将是
    // AuraDSP 自己的值、厂商原始 APO 值永久丢失；首份快照
    // 才是原始基线。其二，写入成败必查并经 meta 的
    // backup_failed 回传，CmdInstall 据此中止——变更已发生
    // 却无备份，比不变更更危险。
    const bool snapExists = RegKeyExists(HKEY_LOCAL_MACHINE, childSub);
    bool snapOk = true;
    if (snapExists) {
        // WIN-34：半写残缺快照补齐缺失键（不覆写已有首份值），
        // 不再把残缺当首份永久保留。
        auto fillMissing = [&](const std::wstring& name, const RegValue& v) {
            if (!RegRead(HKEY_LOCAL_MACHINE, childSub, name))
                snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub, name, v);
        };
        fillMissing(L"Version", RegSz(L"2"));
        fillMissing(L"EndpointId", RegSz(Utf8ToWide(ep.id)));
        fillMissing(L"Direction", RegSz(ep.DirectionTitle()));
        fillMissing(L"HadFxPropertiesKey", RegDword(hadKey ? 1 : 0));
        for (const auto& [kn, v] : snapshot) fillMissing(kn, v);
    }
    if (!snapExists) {
        snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub, L"Version", RegSz(L"2"));
        snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub, L"EndpointId",
                           RegSz(Utf8ToWide(ep.id)));
        snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub, L"DeviceName",
                           RegSz(ep.name));
        snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub, L"Direction",
                           RegSz(ep.DirectionTitle()));
        snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub, L"InstallMode",
                           RegSz(mode));
        snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub,
                           L"HadFxPropertiesKey", RegDword(hadKey ? 1 : 0));
        snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub, L"BackupTimestamp",
                           RegSz(stamp));
        for (const auto& [kn, v] : snapshot) {
            snapOk &= RegWrite(HKEY_LOCAL_MACHINE, childSub, kn, v);
        }
    }

    // 2. 磁盘 .reg / .json 快照
    std::wstring safe;
    for (const wchar_t c : shortGuid) {
        safe += iswalnum(c) ? c : L'_';
        if (safe.size() >= 16) break;
    }
    const std::wstring regFile =
        backupDir + L"\\fx_" + safe + L"_" + stamp + L".reg";
    const std::wstring jsonFile =
        backupDir + L"\\fx_" + safe + L"_" + stamp + L".json";
    bool regExported = false;
    if (hadKey) {
        RunCmd({L"reg", L"export", L"HKLM\\" + fxSub, regFile, L"/y"});
        regExported = FileExists(regFile);
    }

    std::vector<std::pair<std::string, Json>> slotObj;
    for (const auto& [kn, v] : snapshot) {
        slotObj.emplace_back(WideToUtf8(kn), v.ToJson());
    }
    Json meta = Json::Obj({
        {"endpoint", Json::Str(ep.id)},
        {"short_guid", Json::Str(WideToUtf8(shortGuid))},
        {"direction", Json::Str(WideToUtf8(ep.DirectionTitle()))},
        {"had_key", Json::Bool(hadKey)},
        {"reg_file",
         regExported ? Json::Str(WideToUtf8(regFile)) : Json{}},
        {"backup_at", Json::Str(WideToUtf8(stamp))},
        {"install_mode", Json::Str(WideToUtf8(mode))},
        {"schema", Json::Num(2)},
        {"backup_preserved", Json::Bool(snapExists)},
        {"baseline_sanitized", Json::Bool(baselineSanitized)},
        {"slots", Json::Obj(std::move(slotObj))},
    });
    // 与 Python json.dump(indent=2) 的可读落盘等价（缩进不影响解析）。
    const bool jsonOk = WriteFileUtf8(jsonFile, JsonString(meta));
    if (!snapOk || !jsonOk || (hadKey && !regExported)) {
        return Json::Obj({{"backup_failed", Json::Bool(true)}});
    }
    return meta;
}

// ---------------------------------------------------------------------------
// 快照还原（对齐 Python restore_endpoint）
// ---------------------------------------------------------------------------

// 按 RegValue 原类型写回单个值（RestoreEndpoint 与 CmdInstall 的
// 跨模式清理共用；语义与旧 RestoreEndpoint 内部 lambda 逐项一致）。
bool SetRegValueRaw(HKEY k, const std::wstring& name, const RegValue& v) {
    switch (v.type) {
        case REG_SZ:
        case REG_EXPAND_SZ:
            return RegSetValueExW(
                       k, name.c_str(), 0, v.type,
                       reinterpret_cast<const BYTE*>(v.sz.c_str()),
                       static_cast<DWORD>((v.sz.size() + 1) *
                                          sizeof(wchar_t))) ==
                   ERROR_SUCCESS;
        case REG_MULTI_SZ: {
            std::vector<wchar_t> buf;
            for (const auto& str : v.multi) {
                buf.insert(buf.end(), str.begin(), str.end());
                buf.push_back(L'\0');
            }
            buf.push_back(L'\0');
            return RegSetValueExW(
                       k, name.c_str(), 0, REG_MULTI_SZ,
                       reinterpret_cast<const BYTE*>(buf.data()),
                       static_cast<DWORD>(buf.size() * sizeof(wchar_t))) ==
                   ERROR_SUCCESS;
        }
        case REG_DWORD:
            return RegSetValueExW(k, name.c_str(), 0, REG_DWORD,
                                  reinterpret_cast<const BYTE*>(&v.dword),
                                  sizeof(DWORD)) == ERROR_SUCCESS;
        default:
            return RegSetValueExW(k, name.c_str(), 0, v.type, v.raw.data(),
                                  static_cast<DWORD>(v.raw.size())) ==
                   ERROR_SUCCESS;
    }
}

struct RestoreResult {
    bool ok;
    std::wstring message;
};

RestoreResult RestoreEndpoint(const std::wstring& shortId) {
    const std::wstring childSub = std::wstring(kChildApoRoot) + L"\\" + shortId;
    std::map<std::wstring, RegValue> stored;

    for (auto& [n, v] :
         RegEnumValues(HKEY_LOCAL_MACHINE, childSub)) {
        stored[n] = std::move(v);
    }

    // 快照版本先验（W2 书签版本化）：高于本工具支持的版本拒绝
    // 还原，防旧工具按旧语义毁新状态（EAPO 同口径）。
    int snapSchema = 1;
    if (!stored.empty()) {
        const auto it = stored.find(L"Version");
        if (it != stored.end() && it->second.type == REG_SZ) {
            snapSchema = apoplan::SnapshotVersionOf(it->second.sz);
        }
    }

    // 注册表快照缺失 → 回退磁盘 JSON（文件名正序，首个匹配：
    // 最早一份才是未被后续重复 install 污染的原始基线，细审 R-C H-1）。
    if (stored.empty()) {
        const std::wstring dir = BackupDir();
        std::vector<std::wstring> files;
        WIN32_FIND_DATAW fd{};
        HANDLE h = FindFirstFileW((dir + L"\\fx_*.json").c_str(), &fd);
        if (h != INVALID_HANDLE_VALUE) {
            do {
                files.emplace_back(fd.cFileName);
            } while (FindNextFileW(h, &fd));
            FindClose(h);
        }
        std::sort(files.begin(), files.end(), std::less<>());
        for (const auto& f : files) {
            std::string text;
            if (!ReadFileUtf8(dir + L"\\" + f, text)) continue;
            Json d;
            if (!JsonParse(text, d)) continue;
            const Json* sg = d.Find("short_guid");
            const Json* epId = d.Find("endpoint");
            const std::string sgUtf8 =
                (sg && sg->type == Json::Type::Str) ? sg->str : "";
            const std::string epUtf8 =
                (epId && epId->type == Json::Type::Str) ? epId->str : "";
            if (sgUtf8 == WideToUtf8(shortId) ||
                epUtf8.find(WideToUtf8(shortId)) != std::string::npos) {
                const Json* sc = d.Find("schema");
                const int fileSchema =
                    (sc && sc->type == Json::Type::Num)
                        ? static_cast<int>(sc->num)
                        : 1;
                if (fileSchema > 2) {
                    // 过新文件不采信，继续找更旧的兼容文件；若无，
                    // snapSchema 保留过新值，由下方守卫报错。
                    snapSchema = fileSchema;
                    continue;
                }
                snapSchema = fileSchema;
                const Json* dirJ = d.Find("direction");
                stored[L"Direction"] = RegSz(
                    dirJ && dirJ->type == Json::Type::Str
                        ? Utf8ToWide(dirJ->str)
                        : L"Render");
                const Json* hk = d.Find("had_key");
                stored[L"HadFxPropertiesKey"] = RegDword(
                    hk && hk->type == Json::Type::Bool && hk->boolean ? 1 : 0);
                const Json* im = d.Find("install_mode");
                stored[L"InstallMode"] = RegSz(
                    im && im->type == Json::Type::Str ? Utf8ToWide(im->str)
                                                      : L"sfx-efx");
                if (const Json* slots = d.Find("slots");
                    slots && slots->type == Json::Type::Obj) {
                    for (const auto& [k, v] : slots->ObjMembers()) {
                        stored[Utf8ToWide(k)] = RegValue::FromJson(v);
                    }
                }
                break;
            }
        }
    }

    // 载入侧消毒（第九轮）：第九轮之前写下的台账/磁盘快照可能
    // 已被毒化（基线含我方 CLSID），还原前统一消毒，老快照
    // 由此自愈，不必逐台手工清理。
    for (const auto& kn : SlotKeys()) {
        const auto it = stored.find(kn);
        if (it != stored.end() && !it->second.IsSentinel()) {
            it->second = SanitizeBaselineValue(it->second, nullptr);
        }
    }

    if (snapSchema > 2) {
        return {false, L"备份数据版本 " + std::to_wstring(snapSchema) +
                            L" 高于本工具支持的 2，已中止还原（请使用新版 apo_config）"};
    }

    if (stored.empty()) {
        return {false, L"未找到端点 " + shortId + L" 的备份数据"};
    }

    auto storedSz = [&](const std::wstring& n, const std::wstring& dflt) {
        const auto it = stored.find(n);
        return (it != stored.end() && it->second.type == REG_SZ)
                   ? it->second.sz
                   : dflt;
    };
    const std::wstring direction = storedSz(L"Direction", L"Render");
    bool hadKey = true;
    if (const auto it = stored.find(L"HadFxPropertiesKey");
        it != stored.end() && it->second.type == REG_DWORD) {
        hadKey = it->second.dword == 1;
    }
    const std::wstring installMode = storedSz(L"InstallMode", L"sfx-efx");
    const std::wstring fxSub = std::wstring(kMmBase) + L"\\" + direction +
                               L"\\" + shortId + L"\\FxProperties";

    if (!hadKey) {
        // WIN-34：原本无 FxProperties 键也不整键删除——其后厂商/
        // 系统可能已写入新值；只删快照已知槽位与端点 props。
        HKEY k = OpenFxKeyWritable(fxSub);
        if (k) {
            for (const auto& [kn, v] : stored) {
                (void)v;
                RegDeleteValueW(k, kn.c_str());
            }
            RegCloseKey(k);
        }
    } else {
        // 打开走所有权接管退路（第九轮）：FxProperties 的 ACL
        // 拒绝管理员直写时，旧实现在此直接失败、卸载全链中断。
        HKEY k = OpenFxKeyWritable(fxSub);
        if (!k) {
            return {false, L"写入 FxProperties 失败: 无法打开键"};
        }
        auto setValue = [&](const std::wstring& name, const RegValue& v) {
            return SetRegValueRaw(k, name, v);
        };
        bool writeOk = true;
        auto restoreSlot = [&](const std::wstring& kn) {
            const auto it = stored.find(kn);
            if (it == stored.end()) return;
            const RegValue& v = it->second;
            if (v.IsSentinel()) {
                RegDeleteValueW(k, kn.c_str());  // 失败忽略（Python 同）
            } else if (!setValue(kn, v)) {
                writeOk = false;
            }
        };
        if (installMode == L"composite") {
            const std::wstring slot13 = std::wstring(kFxBase) + L",13";
            const std::wstring slot14 = std::wstring(kFxBase) + L",14";
            for (const std::wstring slot : {slot13, slot14}) {
                const auto it = stored.find(slot);
                if (it == stored.end() || it->second.IsSentinel()) {
                    RegDeleteValueW(k, slot.c_str());  // 失败忽略（Python 同）
                } else if (it->second.type == REG_MULTI_SZ) {
                    std::vector<std::wstring> clean;
                    for (const auto& x : it->second.multi) {
                        if (ToLowerW(x) != ToLowerW(std::wstring(kOurClsid)))
                            clean.push_back(x);
                    }
                    if (!clean.empty()) {
                        if (!setValue(slot, RegMulti(clean))) writeOk = false;
                    } else {
                        RegDeleteValueW(k, slot.c_str());
                    }
                }
            }
            // 复合模式下 install 同样改写了 ,0/ProcModes/
            // DisableEnh（全模式共用写段），还原必须一并回滚
            // （细审 R-C H-2）：旧实现只回 ,13/,14，其余槽在
            // 「卸载完成」后仍处修改态。
            for (const auto& kn : SlotKeys()) {
                if (kn == slot13 || kn == slot14) continue;
                restoreSlot(kn);
            }
        } else {
            for (const auto& kn : SlotKeys()) restoreSlot(kn);
        }
        RegCloseKey(k);
        if (!writeOk) return {false, L"写入 FxProperties 失败"};
    }

    // 写后回读验证（第九轮）：任一受管槽位仍含我方 CLSID 即
    // 还原未成——如实失败且**不删台账记录**，保住重试与审计
    // 线索；旧实现写完即删记录，残留自此不可见、不可清。
    if (FxContainsOurs(fxSub)) {
        return {false, L"还原后回读验证失败: FxProperties 仍残留 AuraAPO"};
    }

    RegDeleteKeyW(HKEY_LOCAL_MACHINE, childSub.c_str());
    if (RegEnumSubkeys(HKEY_LOCAL_MACHINE, kChildApoRoot).empty()) {
        RegDeleteKeyW(HKEY_LOCAL_MACHINE, kChildApoRoot);
    }
    return {true, L"端点 " + shortId + L" 恢复完成"};
}

// 无快照端点的现值剥离（第九轮）：现值扫描发现已挂载、台账
// 与磁盘均无快照时（旧版/异源挂载残留），没有「原始值」可还
// 原——按现值把我方 CLSID 从各槽位剥除：单槽等值改空 GUID
// （Windows 无 FX 标记），复合列表剔除我方（剔空删值），他
// 方值一律原样保留。写后回读验证，无残留才算成。
RestoreResult StripOursFromFx(const Endpoint& ep) {
    const std::wstring shortId = ShortGuid(Utf8ToWide(ep.id));
    const std::wstring fxSub = ep.FxSub();
    HKEY k = OpenFxKeyWritable(fxSub);
    if (!k) {
        return {false, L"剥离失败: 无法打开 FxProperties 键"};
    }
    bool writeOk = true;
    const std::wstring fx = kFxBase;
    for (const wchar_t* suffix : {L",1", L",2", L",5", L",6", L",7"}) {
        const std::wstring name = fx + suffix;
        const auto cur = RegRead(HKEY_LOCAL_MACHINE, fxSub, name);
        if (cur && cur->type == REG_SZ &&
            apoplan::GuidEq(cur->sz, kOurClsid)) {
            if (!SetRegValueRaw(k, name, RegSz(kNullGuid))) writeOk = false;
        }
    }
    for (const wchar_t* suffix : {L",13", L",14", L",15"}) {
        const std::wstring name = fx + suffix;
        const auto cur = RegRead(HKEY_LOCAL_MACHINE, fxSub, name);
        if (!cur) continue;
        std::vector<std::wstring> list;
        if (cur->type == REG_MULTI_SZ) {
            list = cur->multi;
        } else if (cur->type == REG_SZ && !cur->sz.empty()) {
            list = {cur->sz};
        } else {
            continue;
        }
        std::vector<std::wstring> clean;
        for (const auto& x : list) {
            if (!apoplan::GuidEq(x, kOurClsid)) clean.push_back(x);
        }
        if (clean.size() == list.size()) continue;
        if (clean.empty()) {
            if (RegDeleteValueW(k, name.c_str()) != ERROR_SUCCESS)
                writeOk = false;
        } else if (!SetRegValueRaw(k, name, RegMulti(clean))) {
            writeOk = false;
        }
    }
    RegCloseKey(k);
    if (!writeOk) return {false, L"剥离失败: 写入 FxProperties 失败"};
    if (FxContainsOurs(fxSub)) {
        return {false, L"剥离后回读验证失败: 仍残留 AuraAPO"};
    }
    return {true, L"端点 " + shortId + L" 已按现值剥离 AuraAPO（无快照）"};
}

// ---------------------------------------------------------------------------
// 命令实现（对齐 Python cmd_* 与 main 的参数/退出码/JSON 形状）
// ---------------------------------------------------------------------------

// --result-file 目标（wmain 填充）：提权子进程的 stdout
// 跨不过 UAC 边界（Start-Process 无法重定向提权进程的
// 输出），结果 JSON 另写一份到此文件，供 App 读取工具
// 自报的真实成败与原因，而不是猜测失败层。
std::wstring g_resultFile;

void Out(const std::string& utf8) {
    // 控制台直写 UTF-16（2026-11-12 用户实测修复）：本工具的字节
    // 流恒为 UTF-8——重定向到管道/文件时原样写出（App 按 UTF-8
    // 解码 JSON，结果文件同口径）；但交互控制台按代码页解码字
    // 节流，默认 936 必乱码，chcp 65001 下 conhost 对分段写入的
    // UTF-8 解码同样不可靠（仍乱码）。真控制台改为转宽字符走
    // WriteConsoleW，与代码页彻底无关。
    static const bool isConsole = [] {
        DWORD mode = 0;
        HANDLE h = GetStdHandle(STD_OUTPUT_HANDLE);
        return h != nullptr && h != INVALID_HANDLE_VALUE &&
               GetFileType(h) == FILE_TYPE_CHAR &&
               GetConsoleMode(h, &mode) != 0;
    }();
    if (isConsole) {
        const int n = MultiByteToWideChar(
            CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
            nullptr, 0);
        if (n > 0) {
            std::wstring w(static_cast<size_t>(n), L'\0');
            MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                static_cast<int>(utf8.size()), w.data(),
                                n);
            DWORD written = 0;
            WriteConsoleW(GetStdHandle(STD_OUTPUT_HANDLE), w.data(),
                          static_cast<DWORD>(w.size()), &written,
                          nullptr);
            return;
        }
    }
    fwrite(utf8.data(), 1, utf8.size(), stdout);
}
void OutLine(const std::string& utf8) {
    Out(utf8);
    Out("\n");
}
void OutJson(const Json& j) {
    const std::string text = JsonString(j);
    OutLine(text);
    if (!g_resultFile.empty()) {
        if (HANDLE h = CreateFileW(g_resultFile.c_str(), GENERIC_WRITE, 0,
                                   nullptr, CREATE_ALWAYS,
                                   FILE_ATTRIBUTE_NORMAL, nullptr);
            h != INVALID_HANDLE_VALUE) {
            DWORD written = 0;
            WriteFile(h, text.data(), static_cast<DWORD>(text.size()),
                      &written, nullptr);
            CloseHandle(h);
        }
    }
}

// ---------------------------------------------------------------------------
// [第四十一轮] 端点 FX 属性集（APO 多端点 v2）：身份令牌 + 声道覆写。
// APO 实例在 Initialize 时经 pAPOSystemEffectsProperties 读回
// （S0 尖刺定案）。附加后由 App 调 endpoint-props 写令牌（+已有
// 覆写期望），声道设置变更时同 verb 更新覆写；分离前 clear。
// mode/fill 参数：0|1=设覆写，clear=撤覆写，keep=不动（读现有
// flags 合成）。实时生效另有参数块 v3 覆写表通道，本 verb 只管
// 持久层（重启/重附加后仍在）。
// ---------------------------------------------------------------------------
// 写端点 FX 属性集本体（无 JSON 发射，供 install --props 同进程
// 复用）：返回 0 = 全部写入成功。flagsOut 可选回带合成后 flags。
int WriteEndpointProps(const Endpoint& ep, bool clearAll,
                       const std::wstring& modeArg,
                       const std::wstring& fillArg, DWORD* flagsOut) {
    const std::wstring base = L"{a5c3d21e-9b47-4f1a-8e6d-2f5b7c904e31}";
    auto propName = [&](int pid) {
        return base + L"," + std::to_wstring(pid);
    };
    HKEY k = OpenFxKeyWritable(ep.FxSub());
    if (!k) return 1;
    if (clearAll) {
        LONG worst = ERROR_SUCCESS;
        for (int pid : {2, 3, 4, 5}) {
            const LONG dr = RegDeleteValueW(k, propName(pid).c_str());
            if (dr != ERROR_SUCCESS && dr != ERROR_FILE_NOT_FOUND)
                worst = dr;
        }
        RegCloseKey(k);
        if (flagsOut) *flagsOut = 0;
        return worst == ERROR_SUCCESS ? 0 : 1;  // WIN-35 不假报成功
    }
    // WIN-35：mode/fill 值域校验（keep/clear/0/1），非法拒绝写入。
    auto validArg = [](const std::wstring& a) {
        return a == L"keep" || a == L"clear" || a == L"0" || a == L"1";
    };
    if (!validArg(modeArg) || !validArg(fillArg)) {
        RegCloseKey(k);
        return 2;
    }
    DWORD flags = 0;
    DWORD sz = sizeof(flags);
    RegQueryValueExW(k, propName(5).c_str(), nullptr, nullptr, (BYTE*)&flags, &sz);
    auto applyOne = [&](const std::wstring& arg, int pid, DWORD bit) -> LONG {
        if (arg == L"keep") return ERROR_SUCCESS;
        if (arg == L"clear") {
            flags &= ~bit;
            // 值不存在即已是 clear 目标态，不算失败（r43：无
            // r41 残留 props 的端点 pid3/pid4 本就不存在，
            // ERROR_FILE_NOT_FOUND 被当失败使 r42 起恒传
            // clear 的附加必报 endpoint_props_failed，宾机
            // 2026-11-17 实证）。
            const LONG dr = RegDeleteValueW(k, propName(pid).c_str());
            return dr == ERROR_FILE_NOT_FOUND ? ERROR_SUCCESS : dr;
        }
        const DWORD v = (DWORD)_wtoi(arg.c_str());
        flags |= bit;
        return RegSetValueExW(k, propName(pid).c_str(), 0, REG_DWORD,
                              (const BYTE*)&v, sizeof(v));
    };
    const std::wstring token = Utf8ToWide(ep.id);
    LONG r1 = RegSetValueExW(k, propName(2).c_str(), 0, REG_SZ,
                             (const BYTE*)token.c_str(),
                             (DWORD)((token.size() + 1) * sizeof(wchar_t)));
    LONG r2 = applyOne(modeArg, 3, 1);
    LONG r3 = applyOne(fillArg, 4, 2);
    LONG r4 = RegSetValueExW(k, propName(5).c_str(), 0, REG_DWORD,
                             (const BYTE*)&flags, sizeof(flags));
    RegCloseKey(k);
    if (flagsOut) *flagsOut = flags;
    return (r1 == 0 && r2 == 0 && r3 == 0 && r4 == 0) ? 0 : 1;
}

int CmdEndpointProps(const std::wstring& substr, bool clearAll,
                     const std::wstring& modeArg, const std::wstring& fillArg) {
    auto eps = FindEndpoints(substr);
    if (eps.size() != 1) {
        OutJson(Json::Obj({{"ok", Json::Bool(false)},
                           {"error", Json::Str("endpoint matches=" +
                                               std::to_string(eps.size()) +
                                               " (need exactly 1)")} }));
        return 2;
    }
    DWORD flags = 0;
    const int rc = WriteEndpointProps(eps[0], clearAll, modeArg, fillArg, &flags);
    if (rc != 0) {
        OutJson(Json::Obj({{"ok", Json::Bool(false)},
                           {"error", Json::Str("fx props write failed (need admin)")}}));
        return 1;
    }
    if (clearAll) {
        OutJson(Json::Obj({{"ok", Json::Bool(true)},
                           {"endpoint", Json::Str(eps[0].id)},
                           {"cleared", Json::Bool(true)}}));
    } else {
        OutJson(Json::Obj({{"ok", Json::Bool(true)},
                           {"endpoint", Json::Str(eps[0].id)},
                           {"flags", Json::Num((double)flags)}}));
    }
    return 0;
}

int CmdStatus(bool asJson, const std::optional<double>& timeout) {
    const bool admin = IsAdmin();
    const auto testenv =
        RegRead(HKEY_LOCAL_MACHINE, kTestEnvKey, kTestEnvVal);
    const double hbTimeout =
        timeout.has_value() ? *timeout : (asJson ? 0.4 : 1.5);
    const Heartbeat hb = ReadHeartbeat(hbTimeout);
    const auto installed = GetInstalledChildApos();

    // 实时端点推断（W2）：不依赖书签，直接读各端点 FxProperties
    // 现值反推挂载形态、原厂跨代归属与推荐档（纯逻辑在
    // apo_install_plan.h）。书签可能缺失/过期，现值才是真相。
    struct LiveEp {
        Endpoint ep;
        apoplan::InferredState inf;
        std::wstring rec;
        bool bookkept = false;
    };
    std::vector<LiveEp> live;
    {
        const bool win81Plus = OsBuildNumber() >= 9600;
        std::vector<std::wstring> keptGuids;
        for (const auto& b : installed) keptGuids.push_back(b.shortGuid);
        for (const auto& ep : FindEndpoints(L"")) {
            apoplan::SlotOccupancy occ = ReadOccupancy(ep);
            LiveEp le;
            le.ep = ep;
            le.inf = apoplan::InferInstallState(occ, kOurClsid);
            le.rec = apoplan::RecommendMode(occ, win81Plus, kOurClsid);
            const std::wstring sg = ShortGuid(Utf8ToWide(ep.id));
            le.bookkept = std::find(keptGuids.begin(), keptGuids.end(),
                                    sg) != keptGuids.end();
            live.push_back(std::move(le));
        }
    }

    // 已挂载清单（第九轮）：存在性以现值扫描为准（live 里
    // oursAnywhere 的端点），字段尽量取台账快照（EndpointId/
    // DeviceName/InstallMode 等 App 消费形状不变）；无台账的
    // 残留端点以现值合成最小字段集。旧实现直接把台账当清单，
    // 台账缺失时面板/卸载与真实挂载状态全面脱节。
    std::vector<InstalledEndpoint> attached;
    for (const auto& le : live) {
        if (!le.inf.oursAnywhere) continue;
        const std::wstring sg = ShortGuid(Utf8ToWide(le.ep.id));
        InstalledEndpoint m;
        m.shortGuid = sg;
        const InstalledEndpoint* rec = nullptr;
        for (const auto& b : installed) {
            if (b.shortGuid == sg) {
                rec = &b;
                break;
            }
        }
        if (rec) {
            m.values = rec->values;
        } else {
            m.values = {
                {L"EndpointId", RegSz(Utf8ToWide(le.ep.id))},
                {L"DeviceName", RegSz(le.ep.name)},
                {L"Direction", RegSz(le.ep.DirectionTitle())},
                {L"InstallMode", RegSz(le.inf.mode)},
            };
        }
        attached.push_back(std::move(m));
    }

    const bool comRegistered =
        RegRead(HKEY_CLASSES_ROOT,
                std::wstring(L"AudioEngine\\AudioProcessingObjects\\") +
                    kOurClsid,
                L"FriendlyName")
            .has_value() &&
        RegRead(HKEY_CLASSES_ROOT,
                std::wstring(L"CLSID\\") + kOurClsid + L"\\InprocServer32",
                L"")
            .has_value();
    // 注册路径现行性（第八轮项 2）：键在不等于指向对——旧版残留
    // 注册指向 System32 旧副本时 com_registered 恒真却永不处理。
    // JSON 的 com_registered 收紧为「键齐 + 路径现行」，另附
    // com_registered_path / com_path_current 供判读。
    const auto registeredPath = RegisteredDllPath();
    const bool comPathCurrent =
        comRegistered && registeredPath.has_value() &&
        FileExists(FindDll()) && SameDllPath(*registeredPath, FindDll());

    if (asJson) {
        std::vector<Json> eps;
        for (const auto& ep : attached) {
            std::vector<std::pair<std::string, Json>> o;
            o.emplace_back("short_guid", Json::Str(WideToUtf8(ep.shortGuid)));
            for (const auto& [n, v] : ep.values) {
                o.emplace_back(WideToUtf8(n), v.ToJson());
            }
            eps.push_back(Json::Obj(std::move(o)));
        }
        OutJson(Json::Obj({
            {"admin", Json::Bool(admin)},
            {"testenv", testenv ? testenv->ToJson() : Json{}},
            {"heartbeat", HeartbeatJson(hb, true)},
            {"com_registered", Json::Bool(comRegistered && comPathCurrent)},
            {"com_registered_path",
             registeredPath ? Json::Str(WideToUtf8(*registeredPath))
                            : Json{}},
            {"com_path_current", Json::Bool(comPathCurrent)},
            {"installed_endpoints", Json::Arr(std::move(eps))},
            {"endpoints", Json::Arr([&] {
                 std::vector<Json> arr;
                 for (const auto& le : live) {
                     arr.push_back(Json::Obj({
                         {"id", Json::Str(le.ep.id)},
                         {"name", Json::Str(WideToUtf8(le.ep.name))},
                         {"direction", Json::Str(le.ep.direction)},
                         {"bookkept", Json::Bool(le.bookkept)},
                         {"inferred_mode",
                          le.inf.mode.empty()
                              ? Json{}
                              : Json::Str(WideToUtf8(le.inf.mode))},
                         {"ours_pre", Json::Bool(le.inf.oursPre)},
                         {"ours_post", Json::Bool(le.inf.oursPost)},
                         {"original_pre",
                          le.inf.originalPre.empty()
                              ? Json{}
                              : Json::Str(WideToUtf8(le.inf.originalPre))},
                         {"original_post",
                          le.inf.originalPost.empty()
                              ? Json{}
                              : Json::Str(WideToUtf8(le.inf.originalPost))},
                         {"recommended_mode",
                          Json::Str(WideToUtf8(le.rec))},
                     }));
                 }
                 return arr;
             }())},
        }));
        return 0;
    }

    OutLine("=== AuraDSP System APO 状态报告 ===");
    OutLine(std::string("管理员权限: ") + (admin ? "True" : "False"));
    OutLine("未签名驱动加载环境 (DisableProtectedAudioDG): " +
            (testenv ? WideToUtf8(testenv->type == REG_DWORD
                                      ? std::to_wstring(testenv->dword)
                                      : testenv->sz)
                     : std::string("(absent=enforced)")));
    OutLine(std::string("COM 组件注册: ") +
            (comRegistered
                 ? (comPathCurrent
                        ? "已就绪"
                        : "已注册但指向旧路径（附加/修复时自动改注册）")
                 : "未注册"));
    if (registeredPath)
        OutLine("  注册路径: " + WideToUtf8(*registeredPath));
    OutLine(std::string("实时音频心跳: ") +
            // 全面复审 S6（APO-9)：心跳存活只证明 APO 实例在跑、
            // 不证明引擎在处理（第五轮面板同口径教训）——文案对齐
            // 「心跳活跃」，不冒称处理中；处理真值看引擎 telemetry。
            (hb.alive ? "心跳活跃" : "静默 (无音频流或未激活)"));
    if (hb.alive) {
        OutLine("  采样率=" + std::to_string(hb.sr) +
                "Hz, 序列号=" + std::to_string(hb.seq) +
                ", 累计帧数=" + std::to_string(hb.frames) +
                ", audiodg_PID=" + std::to_string(hb.pid));
    }
    OutLine("已挂载端点数: " + std::to_string(attached.size()));
    for (const auto& ep : attached) {
        OutLine("  - [" + WideToUtf8(ep.GetSz(L"Direction")) + "] " +
                WideToUtf8(ep.GetSz(L"DeviceName")) + " (" +
                WideToUtf8(ep.shortGuid) +
                ") 模式:" + WideToUtf8(ep.GetSz(L"InstallMode")));
    }
    OutLine("实时端点推断（按注册表现值）:");
    for (const auto& le : live) {
        std::string line =
            "  - " + WideToUtf8(le.ep.name) + " 推断:" +
            (le.inf.mode.empty() ? std::string("未挂载")
                                 : WideToUtf8(le.inf.mode)) +
            " 推荐:" + WideToUtf8(le.rec);
        if (!le.inf.originalPre.empty())
            line += " 原厂流侧:" + WideToUtf8(le.inf.originalPre);
        if (!le.inf.originalPost.empty())
            line += " 原厂设备侧:" + WideToUtf8(le.inf.originalPost);
        OutLine(line);
    }
    return 0;
}


// ---------------------------------------------------------------------------
// doctor（计划书 Part II W3）：APO 环境自检/自修。默认只读六项
// 检查；--fix 逐项修复（需管理员），修复与裁定走既有 JSON/
// result-file 通道。借 EqualizerAPO 的 checkXxx(fix) 与权限自修。
// ---------------------------------------------------------------------------

bool FxKeyWritable(const std::wstring& fxSub) {
    HKEY k = nullptr;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, fxSub.c_str(), 0, KEY_SET_VALUE,
                      &k) != ERROR_SUCCESS) {
        return false;
    }
    RegCloseKey(k);
    return true;
}

bool EnableTokenPrivilege(const wchar_t* name) {
    HANDLE tok = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(),
                          TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
        return false;
    }
    TOKEN_PRIVILEGES tp{};
    tp.PrivilegeCount = 1;
    bool ok = false;
    if (LookupPrivilegeValueW(nullptr, name, &tp.Privileges[0].Luid)) {
        tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
        ok = AdjustTokenPrivileges(tok, FALSE, &tp, sizeof(tp), nullptr,
                                   nullptr) &&
             GetLastError() == ERROR_SUCCESS;
    }
    CloseHandle(tok);
    return ok;
}

// FxProperties 不可写时的退路：接管所有权为 Administrators，再授
// 予 Administrators/SYSTEM 完全控制。仅 doctor --fix 在探针失败
// 时调用；任何一步失败即返回 false（doctor 如实报告未修复）。
// 【r43 不变式】授 DACL 必须与原 DACL 合并（SetEntriesInAcl 传
// 原 DACL），绝不整表替换：原 DACL 载有 Audiosrv /
// AudioEndpointBuilder / TrustedInstaller 等服务 ACE，整表替换
// 会把它们全部剥掉——若被接管的是系统默认端点，音频引擎读不
// 到其端点键，GetDefault/建图全局失败、全机无声（2026-11-17
// 宾机实证定罪）。读不到原 DACL 时宁可修复失败，也不盲替。
bool TakeOwnershipRepair(const std::wstring& fxSub) {
    // SE_TAKE_OWNERSHIP_NAME 在 winnt.h 里是窄字符串常量，
    // 与本函数的宽字符串形参不合，直接用字面量。
    if (!EnableTokenPrivilege(L"SeTakeOwnershipPrivilege")) return false;
    SID_IDENTIFIER_AUTHORITY ntAuth = SECURITY_NT_AUTHORITY;
    PSID admins = nullptr;
    PSID systemSid = nullptr;
    if (!AllocateAndInitializeSid(&ntAuth, 2, SECURITY_BUILTIN_DOMAIN_RID,
                                  DOMAIN_ALIAS_RID_ADMINS, 0, 0, 0, 0, 0,
                                  0, &admins)) {
        return false;
    }
    AllocateAndInitializeSid(&ntAuth, 1, SECURITY_LOCAL_SYSTEM_RID, 0, 0,
                             0, 0, 0, 0, 0, &systemSid);
    bool ok = false;
    HKEY k = nullptr;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, fxSub.c_str(), 0, WRITE_OWNER,
                      &k) == ERROR_SUCCESS) {
        SECURITY_DESCRIPTOR sd{};
        if (InitializeSecurityDescriptor(&sd,
                                         SECURITY_DESCRIPTOR_REVISION) &&
            SetSecurityDescriptorOwner(&sd, admins, FALSE)) {
            ok = RegSetKeySecurity(k, OWNER_SECURITY_INFORMATION, &sd) ==
                 ERROR_SUCCESS;
        }
        RegCloseKey(k);
    }
    if (ok && systemSid) {
        ok = false;
        if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, fxSub.c_str(), 0,
                          WRITE_DAC | READ_CONTROL,
                          &k) == ERROR_SUCCESS) {
            // 先读回原 DACL 与控制位（PROTECTED 决定继承是否
            // 生效，必须原样保留）；读不到即放弃（见函数头
            // r43 不变式）。
            PACL oldDacl = nullptr;
            SECURITY_DESCRIPTOR_CONTROL oldCtrl = 0;
            std::vector<BYTE> sdBuf;
            DWORD need = 0;
            RegGetKeySecurity(k, DACL_SECURITY_INFORMATION, nullptr,
                              &need);
            if (need > 0) {
                sdBuf.resize(need);
                if (RegGetKeySecurity(k, DACL_SECURITY_INFORMATION,
                                      sdBuf.data(), &need) ==
                    ERROR_SUCCESS) {
                    BOOL present = FALSE, dflt = FALSE;
                    if (GetSecurityDescriptorDacl(
                            reinterpret_cast<PSECURITY_DESCRIPTOR>(
                                sdBuf.data()),
                            &present, &oldDacl, &dflt) &&
                        present && oldDacl) {
                        DWORD rev = 0;
                        GetSecurityDescriptorControl(
                            reinterpret_cast<PSECURITY_DESCRIPTOR>(
                                sdBuf.data()),
                            &oldCtrl, &rev);
                    } else {
                        oldDacl = nullptr;
                    }
                }
            }
            if (oldDacl) {
                EXPLICIT_ACCESSW ea[2]{};
                for (int i = 0; i < 2; ++i) {
                    ea[i].grfAccessPermissions = KEY_ALL_ACCESS;
                    ea[i].grfAccessMode = SET_ACCESS;
                    ea[i].grfInheritance =
                        SUB_CONTAINERS_AND_OBJECTS_INHERIT;
                    ea[i].Trustee.TrusteeForm = TRUSTEE_IS_SID;
                    ea[i].Trustee.TrusteeType = TRUSTEE_IS_GROUP;
                }
                ea[0].Trustee.ptstrName =
                    reinterpret_cast<LPWSTR>(admins);
                ea[1].Trustee.ptstrName =
                    reinterpret_cast<LPWSTR>(systemSid);
                PACL dacl = nullptr;
                if (SetEntriesInAclW(2, ea, oldDacl, &dacl) ==
                    ERROR_SUCCESS) {
                    SECURITY_DESCRIPTOR sd{};
                    if (InitializeSecurityDescriptor(
                            &sd, SECURITY_DESCRIPTOR_REVISION) &&
                        SetSecurityDescriptorDacl(&sd, TRUE, dacl,
                                                  FALSE)) {
                        SetSecurityDescriptorControl(
                            &sd, SE_DACL_PROTECTED,
                            oldCtrl & SE_DACL_PROTECTED);
                        ok = RegSetKeySecurity(
                                 k, DACL_SECURITY_INFORMATION,
                                 &sd) == ERROR_SUCCESS;
                    }
                    LocalFree(dacl);
                }
            }
            RegCloseKey(k);
        }
    }
    FreeSid(admins);
    if (systemSid) FreeSid(systemSid);
    return ok;
}

// ---- 第十轮项 2：APO 文件对 audiodg（LocalService）可读 ----
// audiodg 以 LocalService（S-1-5-19）身份加载 AuraApo.dll 与
// 引擎 DLL；per-user 安装目录（AppData 等）默认 ACL 只有
// SYSTEM/管理员/本人，LocalService 无读权 → 附加全绿但 APO
// 永不加载、永不处理（第九轮收口新发现，guest 实证：只授
// driver 目录 + 两 DLL 读权后同次播放 telemetry/心跳立现）。
// 祖先目录遍历不查：LocalService 持 SeChangeNotifyPrivilege
// 可绕过遍历检查，目标文件/目录自身 DACL 决定可读性。

// DACL 中是否存在让 audiodg 身份可读的 ALLOW ACE：直接给
// LocalService，或给 Everyone / Authenticated Users /
// Builtin Users（LocalService 均可匹配）。上述任一 SID 被
// DENY 读则以拒绝为准（本工具只追加 ALLOW、从严评估）。
bool DaclAllowsAudiodgRead(PACL dacl) {
    if (!dacl) return false;
    SID_IDENTIFIER_AUTHORITY ntAuth = SECURITY_NT_AUTHORITY;
    SID_IDENTIFIER_AUTHORITY worldAuth = SECURITY_WORLD_SID_AUTHORITY;
    PSID sids[4] = {nullptr, nullptr, nullptr, nullptr};
    AllocateAndInitializeSid(&ntAuth, 1, SECURITY_LOCAL_SERVICE_RID,
                             0, 0, 0, 0, 0, 0, 0, &sids[0]);
    AllocateAndInitializeSid(&ntAuth, 1,
                             SECURITY_AUTHENTICATED_USER_RID,
                             0, 0, 0, 0, 0, 0, 0, &sids[1]);
    AllocateAndInitializeSid(&ntAuth, 2, SECURITY_BUILTIN_DOMAIN_RID,
                             DOMAIN_ALIAS_RID_USERS, 0, 0, 0, 0, 0, 0,
                             &sids[2]);
    AllocateAndInitializeSid(&worldAuth, 1, SECURITY_WORLD_RID,
                             0, 0, 0, 0, 0, 0, 0, &sids[3]);
    const ACCESS_MASK kReadBits = FILE_READ_DATA | FILE_EXECUTE |
                                  GENERIC_READ | GENERIC_EXECUTE |
                                  GENERIC_ALL | FILE_ALL_ACCESS;
    bool allowed = false;
    for (WORD i = 0; i < dacl->AceCount; ++i) {
        ACE_HEADER* hdr = nullptr;
        if (!GetAce(dacl, i, reinterpret_cast<void**>(&hdr)) || !hdr)
            continue;
        if (hdr->AceType == ACCESS_ALLOWED_ACE_TYPE) {
            const auto* ace = reinterpret_cast<ACCESS_ALLOWED_ACE*>(hdr);
            if ((ace->Mask & kReadBits) == 0) continue;
            const PSID sid = reinterpret_cast<PSID>(
                const_cast<DWORD*>(&ace->SidStart));
            for (PSID s : sids) {
                if (s && EqualSid(sid, s)) allowed = true;
            }
        } else if (hdr->AceType == ACCESS_DENIED_ACE_TYPE) {
            const auto* ace = reinterpret_cast<ACCESS_DENIED_ACE*>(hdr);
            if ((ace->Mask & kReadBits) == 0) continue;
            const PSID sid = reinterpret_cast<PSID>(
                const_cast<DWORD*>(&ace->SidStart));
            for (PSID s : sids) {
                if (s && EqualSid(sid, s)) allowed = false;
            }
        }
    }
    for (PSID s : sids) {
        if (s) FreeSid(s);
    }
    return allowed;
}

bool FileReadableByAudiodg(const std::wstring& path) {
    PACL dacl = nullptr;
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (GetNamedSecurityInfoW(const_cast<LPWSTR>(path.c_str()),
                              SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                              nullptr, nullptr, &dacl, nullptr,
                              &sd) != ERROR_SUCCESS) {
        return false;
    }
    const bool ok = DaclAllowsAudiodgRead(dacl);
    LocalFree(sd);
    return ok;
}

// 给 path 合并追加 LocalService 读+执行 ALLOW ACE（保留既有
// ACE；目录带继承供今后放入的文件，既有文件另行逐个授）。
// 已可读则不动。成功（含本已可读）返回 true。
bool GrantAudiodgRead(const std::wstring& path, bool isDir) {
    if (FileReadableByAudiodg(path)) return true;
    PACL oldDacl = nullptr;
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (GetNamedSecurityInfoW(const_cast<LPWSTR>(path.c_str()),
                              SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                              nullptr, nullptr, &oldDacl, nullptr,
                              &sd) != ERROR_SUCCESS) {
        return false;
    }
    PSID ls = nullptr;
    SID_IDENTIFIER_AUTHORITY ntAuth = SECURITY_NT_AUTHORITY;
    bool ok = false;
    if (AllocateAndInitializeSid(&ntAuth, 1, SECURITY_LOCAL_SERVICE_RID,
                                 0, 0, 0, 0, 0, 0, 0, &ls)) {
        EXPLICIT_ACCESS_W ea{};
        ea.grfAccessPermissions = FILE_GENERIC_READ | FILE_GENERIC_EXECUTE;
        ea.grfAccessMode = GRANT_ACCESS;
        ea.grfInheritance = isDir ? (CONTAINER_INHERIT_ACE |
                                     OBJECT_INHERIT_ACE)
                                  : NO_INHERITANCE;
        ea.Trustee.TrusteeForm = TRUSTEE_IS_SID;
        ea.Trustee.TrusteeType = TRUSTEE_IS_USER;
        ea.Trustee.ptstrName = reinterpret_cast<LPWSTR>(ls);
        PACL newDacl = nullptr;
        if (SetEntriesInAclW(1, &ea, oldDacl, &newDacl) == ERROR_SUCCESS &&
            newDacl) {
            ok = SetNamedSecurityInfoW(
                     const_cast<LPWSTR>(path.c_str()), SE_FILE_OBJECT,
                     DACL_SECURITY_INFORMATION, nullptr, nullptr, newDacl,
                     nullptr) == ERROR_SUCCESS;
            LocalFree(newDacl);
        }
        FreeSid(ls);
    }
    LocalFree(sd);
    return ok && FileReadableByAudiodg(path);
}

// 确保 APO 所在目录与关键 DLL 对 audiodg 可读（install 与
// doctor --fix 共用）。返回 AuraApo.dll 的最终可读状态。
bool EnsureApoFilesReadable() {
    const std::wstring dll = FindDll();
    if (dll.empty()) return false;
    std::wstring dir = dll;
    const size_t slash = dir.find_last_of(L"\\/");
    if (slash != std::wstring::npos) dir = dir.substr(0, slash);
    GrantAudiodgRead(dir, true);
    for (const wchar_t* f :
         {L"AuraApo.dll", L"auradsp_engine_apo.dll",
          L"auradsp_engine.dll", L"apo_config.exe"}) {
        const std::wstring p = dir + L"\\" + f;
        if (FileExists(p)) GrantAudiodgRead(p, false);
    }
    return FileReadableByAudiodg(dll);
}

struct DoctorCheck {
    std::string name;
    bool ok = false;
    std::string detail;
    bool fixed = false;  // 本次 --fix 已修复
};

int CmdDoctor(bool fix, bool asJson) {
    if (fix && !IsAdmin()) {
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("admin_required")},
                {"message", Json::Str("doctor --fix 需要管理员权限")},
            }));
        } else {
            OutLine("FATAL: doctor --fix 需要管理员权限。请使用管理员身份运行或加 --elevate 参数。");
        }
        return 1;
    }
    std::vector<DoctorCheck> checks;
    const auto installed = GetInstalledChildApos();

    // 1. testenv（DisableProtectedAudioDG）
    {
        DoctorCheck c;
        c.name = "testenv";
        auto good = [](const std::optional<RegValue>& v) {
            return v && v->type == REG_DWORD && v->dword == 1;
        };
        c.ok = good(RegRead(HKEY_LOCAL_MACHINE, kTestEnvKey, kTestEnvVal));
        c.detail = c.ok ? "DisableProtectedAudioDG=1"
                        : "DisableProtectedAudioDG 未启用（测试签名 APO 链装不上）";
        if (!c.ok && fix) {
            RegWrite(HKEY_LOCAL_MACHINE, kTestEnvKey, kTestEnvVal,
                     RegDword(1));
            if (good(RegRead(HKEY_LOCAL_MACHINE, kTestEnvKey,
                             kTestEnvVal))) {
                c.ok = true;
                c.fixed = true;
            }
        }
        checks.push_back(c);
    }
    // 2. COM 注册（注册项齐全 + 注册路径指向随包 DLL；只验「路径
    // DLL 存在」会被旧版残留注册蒙混——第八轮项 2 定罪，见
    // ComRegistrationCurrent 注）。
    {
        DoctorCheck c;
        c.name = "com_registration";
        auto probe = [&] { return ComRegistrationCurrent(); };
        c.ok = probe();
        c.detail = c.ok ? "APO 注册项齐全且指向随包 DLL"
                        : "APO 未注册或注册指向旧路径/DLL 缺失";
        if (!c.ok && fix) {
            const std::wstring dll = FindDll();
            if (FileExists(dll)) RunCmd({L"regsvr32", L"/s", dll});
            EnsureComRegistered();
            if (probe()) {
                c.ok = true;
                c.fixed = true;
            }
        }
        checks.push_back(c);
    }
    // 3. AuraApo.dll 在位
    {
        DoctorCheck c;
        c.name = "apo_dll";
        const std::wstring dll = FindDll();
        c.ok = FileExists(dll);
        c.detail = c.ok ? WideToUtf8(dll)
                        : "AuraApo.dll 不在工具同级候选路径";
        checks.push_back(c);
    }
    // 4. 引擎 DLL 在位（WIN-32/A2 铁律：只认 AuraApo.dll 同目录
    // 纪律版 auradsp_engine_apo.dll，普通版在场不算合格——APO
    // 缺纪律版即透传，doctor 不得假绿）。
    {
        DoctorCheck c;
        c.name = "engine_dll";
        const std::wstring dll = FindDll();
        const size_t slash = dll.find_last_of(L"\\/");
        const std::wstring dir =
            slash == std::wstring::npos ? ModuleDir() : dll.substr(0, slash);
        const std::wstring apoDll = dir + L"\\auradsp_engine_apo.dll";
        const std::wstring plainDll = dir + L"\\auradsp_engine.dll";
        if (FileExists(apoDll)) {
            c.ok = true;
            c.detail = WideToUtf8(apoDll);
        } else if (FileExists(plainDll)) {
            c.ok = false;
            c.detail = "仅普通版 auradsp_engine.dll 在场，纪律版 "
                       "auradsp_engine_apo.dll 缺失（APO 将透传）";
        } else {
            c.detail = "auradsp_engine_apo.dll 缺失（APO 将透传）";
        }
        checks.push_back(c);
    }
    // 5. 已挂载端点 FxProperties 可写探针
    {
        DoctorCheck c;
        c.name = "fx_writable";
        std::vector<std::pair<std::wstring, std::wstring>> bad;
        // 检查集合 = 台账 ∪ 现值挂载（第九轮）：无台账的残留
        // 端点同样要查可写性——旧实现只查台账，残留端点恒报
        // 「全部可写（0 个）」假绿。
        std::map<std::wstring, std::wstring> fxByGuid;
        for (const auto& ep : installed) {
            fxByGuid[ep.shortGuid] =
                std::wstring(kMmBase) + L"\\" +
                ep.GetSz(L"Direction") + L"\\" + ep.shortGuid +
                L"\\FxProperties";
        }
        for (const auto& la : ScanLiveAttached()) {
            fxByGuid.emplace(la.shortGuid, la.ep.FxSub());
        }
        for (const auto& [guid, fxSub] : fxByGuid) {
            if (!FxKeyWritable(fxSub)) bad.emplace_back(guid, fxSub);
        }
        c.ok = bad.empty();
        if (c.ok) {
            c.detail = "已挂载端点 FxProperties 全部可写（" +
                       std::to_string(fxByGuid.size()) + " 个）";
        } else {
            std::string list;
            for (const auto& [g, f] : bad) {
                if (!list.empty()) list += ",";
                list += WideToUtf8(g);
            }
            c.detail = "不可写端点: " + list;
        }
        if (!c.ok && fix) {
            bool allFixed = true;
            for (const auto& [g, f] : bad) {
                if (!TakeOwnershipRepair(f) || !FxKeyWritable(f))
                    allFixed = false;
            }
            if (allFixed) {
                c.ok = true;
                c.fixed = true;
                c.detail += "（接管所有权后已可写）";
            }
        }
        checks.push_back(c);
    }
    // 6. 快照版本（过新只报告，不自动修）
    {
        DoctorCheck c;
        c.name = "snapshot_versions";
        std::string tooNew;
        for (const auto& ep : installed) {
            const RegValue* v = ep.Get(L"Version");
            if (v && v->type == REG_SZ &&
                !apoplan::SnapshotVersionSupported(v->sz)) {
                if (!tooNew.empty()) tooNew += ",";
                tooNew += WideToUtf8(ep.shortGuid);
            }
        }
        c.ok = tooNew.empty();
        c.detail = c.ok ? "已挂载端点快照版本均受支持"
                        : "过新快照端点: " + tooNew + "（需新版工具）";
        checks.push_back(c);
    }

    // 7. APO DLL 对 audiodg（LocalService）可读（第十轮项 2：
    // per-user 目录 ACL 无 LocalService 时附加全绿但不处理）
    {
        DoctorCheck c;
        c.name = "dll_audiodg_readable";
        const std::wstring dll = FindDll();
        auto probe = [&] {
            return FileExists(dll) && FileReadableByAudiodg(dll);
        };
        c.ok = probe();
        c.detail = c.ok ? "AuraApo.dll 对 LocalService 可读"
                        : "AuraApo.dll 对 LocalService 不可读"
                          "（per-user 目录 ACL）—audiodg 加载不了";
        if (!c.ok && fix) {
            EnsureApoFilesReadable();
            if (probe()) {
                c.ok = true;
                c.fixed = true;
            }
        }
        checks.push_back(c);
    }

    // 8. 文件中转根（资源计划 P4）：%ProgramData%\AuraDSP\
    // apo-assets 存在且 LocalService 可读——APO 模式卷积/DDC
    // 的文件副本落点；App 运行时也会自建 + icacls，此处为安
    // 装期/巡检口径的同一检查。--fix 创建并授权。
    {
        DoctorCheck c;
        c.name = "transit_dir";
        wchar_t pd[MAX_PATH] = {};
        DWORD n = GetEnvironmentVariableW(L"ProgramData", pd, MAX_PATH);
        std::wstring root = (n > 0 && n < MAX_PATH) ? pd : L"C:\\ProgramData";
        root += L"\\AuraDSP\\apo-assets";
        auto probe = [&] {
            DWORD attr = GetFileAttributesW(root.c_str());
            return attr != INVALID_FILE_ATTRIBUTES &&
                   (attr & FILE_ATTRIBUTE_DIRECTORY) &&
                   FileReadableByAudiodg(root);
        };
        c.ok = probe();
        c.detail = c.ok ? "中转根存在且对 LocalService 可读"
                        : "中转根缺失或 LocalService 不可读"
                          "（APO 模式卷积/DDC 文件副本无处落）";
        if (!c.ok && fix) {
            std::wstring parent = root.substr(0, root.find_last_of(L'\\'));
            CreateDirectoryW(parent.c_str(), nullptr);
            CreateDirectoryW(root.c_str(), nullptr);
            GrantAudiodgRead(root, true);
            if (probe()) {
                c.ok = true;
                c.fixed = true;
            }
        }
        checks.push_back(c);
    }

    bool allOk = true;
    for (const auto& c : checks) allOk = allOk && c.ok;
    if (asJson) {
        std::vector<Json> arr;
        for (const auto& c : checks) {
            arr.push_back(Json::Obj({
                {"name", Json::Str(c.name)},
                {"ok", Json::Bool(c.ok)},
                {"detail", Json::Str(c.detail)},
                {"fixed", Json::Bool(c.fixed)},
            }));
        }
        OutJson(Json::Obj({
            {"ok", Json::Bool(allOk)},
            {"fix", Json::Bool(fix)},
            {"checks", Json::Arr(std::move(arr))},
        }));
    } else {
        OutLine("=== AuraDSP APO 环境自检 (doctor) ===");
        for (const auto& c : checks) {
            OutLine(std::string(c.ok ? "[OK] " : "[FAIL] ") + c.name +
                    ": " + c.detail + (c.fixed ? "（已修复）" : ""));
        }
        OutLine(allOk ? "结论: 全部通过"
                      : "结论: 有未通过项（可修项用 --fix 处理）");
    }
    return allOk ? 0 : 1;
}

int CmdInstall(const std::wstring& substr, std::wstring mode, bool force,
               bool asJson, apoplan::Only onlyReq,
               const std::wstring& propsMode = L"",
               const std::wstring& propsFill = L"") {
    if (!IsAdmin()) {
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("admin_required")},
                {"message", Json::Str("安装 System APO 需要管理员权限")},
            }));
        } else {
            OutLine("FATAL: 安装 System APO 需要管理员权限。请使用管理员身份运行或加 --elevate 参数。");
        }
        return 1;
    }

    const auto hits = FindEndpoints(substr);
    if (hits.empty()) {
        const std::string msg =
            "未找到匹配 '" + WideToUtf8(substr) + "' 的音频端点";
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("no_endpoint")},
                {"message", Json::Str(msg)},
            }));
        } else {
            OutLine("FATAL: " + msg);
        }
        return 1;
    }
    if (hits.size() > 1) {
        const std::string msg = "匹配到多个端点 (" +
                                 std::to_string(hits.size()) +
                                 "个)，请提供更精确的名称子串";
        if (asJson) {
            std::vector<Json> cands;
            for (const auto& h : hits) {
                cands.push_back(Json::Obj({
                    {"id", Json::Str(h.id)},
                    {"direction", Json::Str(h.direction)},
                    {"name", Json::Str(WideToUtf8(h.rawName))},
                    {"friendlyName", Json::Str(WideToUtf8(h.friendlyName))},
                }));
            }
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("ambiguous")},
                {"message", Json::Str(msg)},
                {"candidates", Json::Arr(std::move(cands))},
            }));
        } else {
            OutLine("FATAL: " + msg + ":");
            for (const auto& h : hits) {
                OutLine("  - " + WideToUtf8(h.name) + " (ID: " + h.id + ")");
            }
        }
        return 1;
    }

    const Endpoint& ep = hits[0];
    const std::wstring name = ep.name;
    const std::wstring lower = ToLowerW(name);
    const bool isVirtual = lower.find(L"voicemeeter") != std::wstring::npos ||
                           lower.find(L"virtual") != std::wstring::npos ||
                           lower.find(L"cable") != std::wstring::npos;
    if (!isVirtual && !force) {
        const std::string msg = "目标为物理声卡设备 '" + WideToUtf8(name) +
                                "'。为保护系统原生驱动，必须显式指定 --force 才能挂载";
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("physical_device_requires_force")},
                {"message", Json::Str(msg)},
            }));
        } else {
            OutLine("WARN: " + msg);
        }
        return 2;
    }

    const bool win7 = IsWin7OrEarlier();
    // 安装计划（计划书 Part II W1）：模式/前后混限定/端点方向/OS
    // 代际 → 写集合与跨模式清理集合，纯逻辑在 apo_install_plan.h。
    const bool isCapture = ToLowerA(ep.direction) == "capture";
    const apoplan::InstallPlan plan =
        apoplan::ResolveInstallPlan(mode, onlyReq, isCapture, win7);
    if (!plan.valid) {
        const std::string msg =
            "--only post 与 --mode sfx-only 不能组合（sfx-only 只有流侧位置）";
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("invalid_only")},
                {"message", Json::Str(msg)},
            }));
        } else {
            OutLine("FATAL: " + msg);
        }
        return 2;
    }
    mode = plan.mode;

    if (!EnsureComRegistered()) {
        const std::string msg = "AuraApo.dll 未注册且自动注册失败";
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("apo_dll_register_failed")},
                {"message", Json::Str(msg)},
            }));
        } else {
            OutLine("FATAL: " + msg);
        }
        return 1;
    }

    // 第十轮项 2：确保 audiodg（LocalService）能读 APO/引擎
    // DLL——per-user 安装目录默认 ACL 无 LocalService，附加会
    // 全绿但永不处理。结果进 JSON 的 acl_granted，绝不静默。
    const bool aclOk = EnsureApoFilesReadable();

    const auto testenv =
        RegRead(HKEY_LOCAL_MACHINE, kTestEnvKey, kTestEnvVal);
    if (!testenv || testenv->type != REG_DWORD || testenv->dword != 1) {
        RegWrite(HKEY_LOCAL_MACHINE, kTestEnvKey, kTestEnvVal, RegDword(1));
    }

    Json meta = BackupEndpoint(ep, mode);
    if (const Json* bf = meta.Find("backup_failed");
        bf && bf->type == Json::Type::Bool && bf->boolean) {
        const std::string msg = "备份端点原始值失败，已中止安装（未做任何改动）";
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("backup_failed")},
                {"message", Json::Str(msg)},
            }));
        } else {
            OutLine("FATAL: " + msg);
        }
        return 1;
    }

    const std::wstring shortGuid = ShortGuid(Utf8ToWide(ep.id));
    const std::wstring fxSub = ep.FxSub();
    const std::wstring childSub =
        std::wstring(kChildApoRoot) + L"\\" + shortGuid;
    const std::vector<std::wstring> slotKeys = SlotKeys();
    // 写成败必查（细审 R-C M-2）：旧实现 RegCreateKeyEx 失败
    // 整段静默跳过、RegSetValueExW 返回值全弃，末尾仍报
    // ok:true——ACL 异常/DLL 缺失时全链假成功。
    bool fxOk = true;
    // WIN-33（2026-12-28）：Association 维持写空 GUID（Windows 无 FX
    // 标记）；原值非空且非空 GUID 时记录覆盖标记，安装结果/日志可见。
    bool associationOverwritten = false;
    {
        const auto curAssoc = RegRead(HKEY_LOCAL_MACHINE, fxSub, slotKeys[0]);
        if (curAssoc &&
            (curAssoc->type == REG_SZ || curAssoc->type == REG_EXPAND_SZ) &&
            apoplan::AssociationOverwritten(curAssoc->sz)) {
            associationOverwritten = true;
        }
    }
    // 打开走所有权接管退路（第九轮）：ACL 拒写时旧实现整段
    // 跳过式失败的面已收窄为 fx_write_failed，但不做接管重试
    // 会让可修的端点恒装不上（doctor 探针同路径已证可修）。
    HKEY k = OpenFxKeyWritable(fxSub);
    if (k) {
        auto setSz = [&](const std::wstring& n, const std::wstring& v) {
            if (RegSetValueExW(
                    k, n.c_str(), 0, REG_SZ,
                    reinterpret_cast<const BYTE*>(v.c_str()),
                    static_cast<DWORD>((v.size() + 1) * sizeof(wchar_t))) !=
                ERROR_SUCCESS) {
                fxOk = false;
            }
        };
        setSz(std::wstring(kFxBase) + L",0", kNullGuid);
        // 跨模式清理（计划书 Part II W1，借 EqualizerAPO）：本次
        // 不写的其他代际/模式槽位恢复到首份快照原始值，消除换
        // 模式残留双注册。快照条目缺失时退化为按现值剥离我方
        // CLSID。删除失败忽略（值不存在即 no-op，与 restore
        // 同）；写回失败计入 fxOk 诚实上报。
        for (const int idx : plan.foreignIdx) {
            const std::wstring& slot = slotKeys[idx];
            const auto stored =
                RegRead(HKEY_LOCAL_MACHINE, childSub, slot);
            if (stored && stored->IsSentinel()) {
                RegDeleteValueW(k, slot.c_str());
            } else if (stored) {
                // 跨模式清理写回的基线同样消毒（第九轮）：旧
                // 台账里的毒化基线不能借清理之名把我方 CLSID
                // 再写回 foreign 槽位。
                RegValue v = SanitizeBaselineValue(*stored, nullptr);
                if (v.type == REG_MULTI_SZ) {
                    std::vector<std::wstring> clean;
                    for (const auto& x : v.multi) {
                        if (ToLowerW(x) !=
                            ToLowerW(std::wstring(kOurClsid)))
                            clean.push_back(x);
                    }
                    v.multi = clean;
                }
                if (v.type == REG_MULTI_SZ && v.multi.empty()) {
                    RegDeleteValueW(k, slot.c_str());
                } else if (!SetRegValueRaw(k, slot, v)) {
                    fxOk = false;
                }
            } else {
                const auto cur =
                    RegRead(HKEY_LOCAL_MACHINE, fxSub, slot);
                if (cur && cur->type == REG_SZ &&
                    ToLowerW(cur->sz) ==
                        ToLowerW(std::wstring(kOurClsid))) {
                    RegDeleteValueW(k, slot.c_str());
                } else if (cur && cur->type == REG_MULTI_SZ) {
                    std::vector<std::wstring> clean;
                    for (const auto& x : cur->multi) {
                        if (ToLowerW(x) !=
                            ToLowerW(std::wstring(kOurClsid)))
                            clean.push_back(x);
                    }
                    if (clean.size() != cur->multi.size()) {
                        if (clean.empty()) {
                            RegDeleteValueW(k, slot.c_str());
                        } else if (!SetRegValueRaw(
                                       k, slot, RegMulti(clean))) {
                            fxOk = false;
                        }
                    }
                }
            }
        }
        for (const int idx : plan.singleIdx) {
            setSz(slotKeys[idx], kOurClsid);
        }
        for (const int idx : plan.multiIdx) {
            const std::wstring& slot = slotKeys[idx];
            const auto existing =
                RegRead(HKEY_LOCAL_MACHINE, fxSub, slot);
            std::vector<std::wstring> list;
            if (existing && existing->type == REG_MULTI_SZ) {
                list = apoplan::SeedGuidList(true, L"", existing->multi);
            } else if (existing && existing->type == REG_SZ) {
                list = apoplan::SeedGuidList(false, existing->sz, {});
            }
            list = apoplan::AppendGuidIfMissing(std::move(list), kOurClsid);
            std::vector<wchar_t> buf;
            for (const auto& str : list) {
                buf.insert(buf.end(), str.begin(), str.end());
                buf.push_back(L'\0');
            }
            buf.push_back(L'\0');
            if (RegSetValueExW(
                    k, slot.c_str(), 0, REG_MULTI_SZ,
                    reinterpret_cast<const BYTE*>(buf.data()),
                    static_cast<DWORD>(buf.size() * sizeof(wchar_t))) !=
                ERROR_SUCCESS) {
                fxOk = false;
            }
        }
        if (!win7) {
            for (const int pos : plan.procModePos) {
                const std::wstring pmKey =
                    std::wstring(kProcModes) + L"," + std::to_wstring(pos);
                const auto cur = RegRead(HKEY_LOCAL_MACHINE, fxSub, pmKey);
                std::vector<std::wstring> modes;
                bool needSet = !cur.has_value();
                if (cur) {
                    if (cur->type == REG_MULTI_SZ) {
                        modes = cur->multi;
                        needSet = !apoplan::ListHas(modes, kDefaultMode);
                    } else if (cur->type == REG_SZ) {
                        modes = apoplan::SeedGuidList(false, cur->sz, {});
                        needSet = true;
                    } else {
                        needSet = true;
                    }
                }
                if (needSet) {
                    modes = apoplan::MergeProcessingModes(modes, kDefaultMode);
                    if (!SetRegValueRaw(k, pmKey, RegMulti(modes))) {
                        fxOk = false;
                    }
                }
            }
        }
        RegDeleteValueW(k, (std::wstring(kDisableEnh) + L",5").c_str());
        RegCloseKey(k);
    } else {
        fxOk = false;
    }
    if (fxOk) {
        // 写后回读验证（第九轮）：逐计划槽位核对现值——本应
        // 写入我方的槽位必须在、本应清净的 foreign 槽位不得
        // 残留我方（清理里的删除失败旧实现被忽略，正由此漏
        // 网）；任一不符即按 fx_write_failed 如实失败，不报
        // 假成功。
        for (const int idx : plan.singleIdx) {
            const auto v = RegRead(HKEY_LOCAL_MACHINE, fxSub, slotKeys[idx]);
            if (!v || v->type != REG_SZ ||
                !apoplan::GuidEq(v->sz, kOurClsid)) {
                fxOk = false;
            }
        }
        for (const int idx : plan.multiIdx) {
            const auto v = RegRead(HKEY_LOCAL_MACHINE, fxSub, slotKeys[idx]);
            bool has = false;
            if (v && v->type == REG_MULTI_SZ)
                has = apoplan::ListHas(v->multi, kOurClsid);
            if (v && v->type == REG_SZ)
                has = apoplan::GuidEq(v->sz, kOurClsid);
            if (!has) fxOk = false;
        }
        for (const int idx : plan.foreignIdx) {
            const auto v = RegRead(HKEY_LOCAL_MACHINE, fxSub, slotKeys[idx]);
            if (v && v->type == REG_SZ &&
                apoplan::GuidEq(v->sz, kOurClsid)) {
                fxOk = false;
            }
            if (v && v->type == REG_MULTI_SZ &&
                apoplan::ListHas(v->multi, kOurClsid)) {
                fxOk = false;
            }
        }
        if (!win7) {
            for (const int pos : plan.procModePos) {
                const std::wstring pmKey =
                    std::wstring(kProcModes) + L"," + std::to_wstring(pos);
                const auto v = RegRead(HKEY_LOCAL_MACHINE, fxSub, pmKey);
                if (!v || v->type != REG_MULTI_SZ ||
                    !apoplan::ListHas(v->multi, kDefaultMode)) {
                    fxOk = false;
                }
            }
        }
    }
    if (!fxOk) {
        const std::string msg = "写入 FxProperties 失败（注册表键不可写）";
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("fx_write_failed")},
                {"message", Json::Str(msg)},
            }));
        } else {
            OutLine("FATAL: " + msg);
        }
        return 1;
    }

    // 身份令牌 + 声道覆写（第四十一轮）：在音频服务重启之前写，
    // 使重启后首批实例的 Initialize 即读到（同一次提权内完成，
    // 避免附加后再弹一次 UAC）。
    int propsRc = 0;
    if (!propsMode.empty()) {
        propsRc = WriteEndpointProps(ep, false, propsMode, propsFill, nullptr);
        if (propsRc != 0) {
            const std::string msg =
                "端点身份/覆写属性写入失败（APO 已挂载，可重试附加以补写）";
            if (asJson) {
                OutJson(Json::Obj({
                    {"ok", Json::Bool(false)},
                    {"error", Json::Str("endpoint_props_failed")},
                    {"message", Json::Str(msg)},
                    {"endpoint_id", Json::Str(ep.id)},
                }));
            } else {
                OutLine("FATAL: " + msg);
            }
            return 1;
        }
    }

    const bool restarted = RestartAudio();

    if (asJson) {
        OutJson(Json::Obj({
            {"ok", Json::Bool(true)},
            {"endpoint_id", Json::Str(ep.id)},
            {"short_guid", Json::Str(WideToUtf8(shortGuid))},
            {"name", Json::Str(WideToUtf8(name))},
            {"mode", Json::Str(WideToUtf8(mode))},
            {"only", plan.only == apoplan::Only::Pre
                         ? Json::Str("pre")
                         : plan.only == apoplan::Only::Post
                               ? Json::Str("post")
                               : Json{}},
            {"capture_pre_only", Json::Bool(plan.capturePreOnly)},
            {"backup", std::move(meta)},
            {"audio_restarted", Json::Bool(restarted)},
            {"acl_granted", Json::Bool(aclOk)},
            {"associationOverwritten", Json::Bool(associationOverwritten)},
        }));
    } else {
        OutLine("成功将 AuraAPO 挂载到 '" + WideToUtf8(name) + "' (" +
                WideToUtf8(shortGuid) + ")");
        OutLine("挂载模式: " + WideToUtf8(mode) +
                (plan.only == apoplan::Only::Pre
                     ? ", 位置限定: pre" +
                           std::string(plan.capturePreOnly
                                           ? "（捕获端点默认）"
                                           : "")
                     : plan.only == apoplan::Only::Post
                           ? ", 位置限定: post"
                           : "") +
                ", 音频服务重启: " + (restarted ? "成功" : "重试中"));
        if (associationOverwritten) {
            OutLine("Association 原值非空，已覆写为空 GUID（associationOverwritten）");
        }
    }
    return 0;
}

int CmdUninstall(const std::wstring& target, bool asJson) {
    if (!IsAdmin()) {
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("admin_required")},
                {"message", Json::Str("卸载 System APO 需要管理员权限")},
            }));
        } else {
            OutLine("FATAL: 卸载 System APO 需要管理员权限。请使用管理员身份运行或加 --elevate 参数。");
        }
        return 1;
    }

    const auto installed = GetInstalledChildApos();
    // 工作集 = 台账 ∪ 现值挂载（第九轮）：台账端点走快照还
    // 原；现值挂载而无台账者（旧版/异源残留）走现值剥离。
    // 旧实现只有台账一集，残留端点对卸载完全不可见。
    const auto liveAttached = ScanLiveAttached();
    std::vector<const LiveAttached*> liveOnly;
    for (const auto& la : liveAttached) {
        bool bookkept = false;
        for (const auto& b : installed) {
            if (b.shortGuid == la.shortGuid) {
                bookkept = true;
                break;
            }
        }
        if (!bookkept) liveOnly.push_back(&la);
    }
    if (installed.empty() && liveAttached.empty()) {
        const std::string msg = "未发现任何挂载了 AuraAPO 的端点";
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(true)},
                {"restored", Json::Arr({})},
                {"message", Json::Str(msg)},
            }));
        } else {
            OutLine(msg);
        }
        return 0;
    }

    std::vector<const InstalledEndpoint*> toRestore;
    std::vector<const LiveAttached*> toStrip;
    const std::wstring tLower = ToLowerW(target);
    if (target.empty() || tLower == L"all" || tLower == L"*") {
        for (const auto& ep : installed) toRestore.push_back(&ep);
        for (const auto* la : liveOnly) toStrip.push_back(la);
    } else {
        for (const auto& ep : installed) {
            if (ContainsCi(ep.shortGuid, target) ||
                ContainsCi(ep.GetSz(L"DeviceName"), target) ||
                ContainsCi(ep.GetSz(L"EndpointId"), target)) {
                toRestore.push_back(&ep);
            }
        }
        for (const auto* la : liveOnly) {
            if (ContainsCi(la->shortGuid, target) ||
                ContainsCi(la->ep.name, target) ||
                ContainsCi(Utf8ToWide(la->ep.id), target)) {
                toStrip.push_back(la);
            }
        }
    }
    if (toRestore.empty() && toStrip.empty()) {
        const std::string msg =
            "未找到匹配 '" + WideToUtf8(target) + "' 的已安装端点";
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(false)},
                {"error", Json::Str("not_found")},
                {"message", Json::Str(msg)},
            }));
        } else {
            OutLine("WARN: " + msg);
        }
        return 1;
    }

    std::vector<Json> restored;
    std::vector<std::pair<std::wstring, RestoreResult>> restoredText;
    for (const auto* ep : toRestore) {
        RestoreResult r = RestoreEndpoint(ep->shortGuid);
        restored.push_back(Json::Obj({
            {"short_guid", Json::Str(WideToUtf8(ep->shortGuid))},
            {"ok", Json::Bool(r.ok)},
            {"message", Json::Str(WideToUtf8(r.message))},
        }));
        restoredText.emplace_back(ep->shortGuid, r);
    }
    for (const auto* la : toStrip) {
        RestoreResult r = StripOursFromFx(la->ep);
        restored.push_back(Json::Obj({
            {"short_guid", Json::Str(WideToUtf8(la->shortGuid))},
            {"ok", Json::Bool(r.ok)},
            {"message", Json::Str(WideToUtf8(r.message))},
            {"stripped", Json::Bool(true)},
        }));
        restoredText.emplace_back(la->shortGuid, r);
    }

    // 全部卸载后清理全局未签名开关（testenv.json 从未由脚本写入时
    // prev 恒为空 → 删除该值，与 Python 版行为一致）。「全部」
    // 以现值扫描为准（第九轮）：任一端点仍挂载（含本次未选中
    // 的目标）即不清——旧实现按台账判空，残留端点尚在挂载时
    // 把 testenv 关掉，受保护 audiodg 拒载未签名 APO、音频图
    // 构建失败整机无声（vm-win10 第九轮事件的放大器）。
    const auto remaining = ScanLiveAttached();
    if (remaining.empty()) {
        std::optional<DWORD> prev;
        std::string text;
        if (ReadFileUtf8(BackupDir() + L"\\testenv.json", text)) {
            Json d;
            if (JsonParse(text, d)) {
                if (const Json* v = d.Find("DisableProtectedAudioDG");
                    v && v->type == Json::Type::Num) {
                    prev = static_cast<DWORD>(v->num);
                }
            }
        }
        if (!prev) {
            HKEY k = nullptr;
            if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, kTestEnvKey, 0,
                              KEY_SET_VALUE, &k) == ERROR_SUCCESS) {
                RegDeleteValueW(k, kTestEnvVal);
                RegCloseKey(k);
            }
        } else {
            RegWrite(HKEY_LOCAL_MACHINE, kTestEnvKey, kTestEnvVal,
                     RegDword(*prev));
        }
    }

    const bool restarted = RestartAudio();

    // 顶层 ok 必须反映端点级成败（细审 R-C M-1）：旧实现恒
    // true，某端点还原失败时 App 全链假报卸载成功、APO 实
    // 际仍挂载而用户无从知晓。
    bool allOk = true;
    for (const auto& [guid, r] : restoredText) {
        if (!r.ok) allOk = false;
    }

    if (asJson) {
        std::vector<std::pair<std::string, Json>> fields;
        fields.emplace_back("ok", Json::Bool(allOk));
        fields.emplace_back("restored", Json::Arr(std::move(restored)));
        fields.emplace_back("audio_restarted", Json::Bool(restarted));
        fields.emplace_back(
            "remaining_count",
            Json::Num(static_cast<double>(remaining.size())));
        fields.emplace_back("testenv_kept",
                            Json::Bool(!remaining.empty()));
        if (!allOk) {
            fields.emplace_back(
                "message", Json::Str("部分端点还原失败，见 restored 明细"));
        }
        OutJson(Json::Obj(std::move(fields)));
    } else {
        for (const auto& [guid, r] : restoredText) {
            OutLine("还原结果: " + WideToUtf8(guid) + " -> " +
                    WideToUtf8(r.message));
        }
        if (!remaining.empty()) {
            OutLine("仍有 " + std::to_string(remaining.size()) +
                    " 个端点挂载，保留未签名加载环境（testenv）不清");
        }
        OutLine(std::string("音频服务重启: ") + (restarted ? "成功" : "失败"));
    }
    return allOk ? 0 : 1;
}

// --elevate 自提权（对齐 Python run_elevated：RunAs 重拉自身并透传退出码）。
int RelaunchElevated(const std::vector<std::wstring>& args) {
    wchar_t exe[MAX_PATH * 4];
    GetModuleFileNameW(nullptr, exe, MAX_PATH * 4);
    std::wstring params;
    for (const auto& a : args) {
        if (a == L"--elevate") continue;
        if (!params.empty()) params += L' ';
        params += QuoteArg(a);
    }
    SHELLEXECUTEINFOW sei{};
    sei.cbSize = sizeof(sei);
    sei.fMask = SEE_MASK_NOCLOSEPROCESS;
    sei.lpVerb = L"runas";
    sei.lpFile = exe;
    sei.lpParameters = params.c_str();
    sei.nShow = SW_SHOWNORMAL;
    if (!ShellExecuteExW(&sei)) return 1;
    DWORD code = 1;
    if (sei.hProcess) {
        WaitForSingleObject(sei.hProcess, INFINITE);
        GetExitCodeProcess(sei.hProcess, &code);
        CloseHandle(sei.hProcess);
    }
    return static_cast<int>(code);
}

void PrintHelp() {
    OutLine("apo_config — AuraAPO 端点安装/注册表原子保护/卸载/服务重启与心跳握手（原生版）");
    OutLine("用法:");
    OutLine("  apo_config status [--timeout <秒>] [--json]");
    OutLine("  apo_config verify-heartbeat [--timeout <秒>] [--json]");
    OutLine("  apo_config install <端点名子串> --yes [--force] [--mode sfx-efx|composite|sfx-only|win7-sapo] [--only pre|post] [--props <mode> <fill>] [--json] [--elevate] [--result-file <文件>]");
    OutLine("  apo_config uninstall [目标] --yes [--json] [--elevate] [--result-file <文件>]");
    OutLine("  apo_config testenv-on | testenv-off [--force] [--json] [--elevate]");
    OutLine("  apo_config doctor [--fix] [--json] [--elevate] [--result-file <文件>]");
    OutLine("  apo_config endpoint-props <端点子串> <mode:0|1|keep|clear> <fill:0|1|keep|clear> [--json] [--elevate] [--result-file <文件>]");
    OutLine("  apo_config endpoint-props-clear <端点子串> [--json] [--elevate] [--result-file <文件>]");
}

}  // namespace

int wmain(int argc, wchar_t* argv[]) {
    _setmode(_fileno(stdout), _O_BINARY);
    std::vector<std::wstring> args;
    for (int i = 1; i < argc; ++i) args.emplace_back(argv[i]);

    bool hasElevate = false;
    bool asJson = false;
    for (const auto& a : args) {
        if (a == L"--elevate") hasElevate = true;
        if (a == L"--json") asJson = true;
    }
    for (size_t i = 0; i + 1 < args.size(); ++i) {
        if (args[i] == L"--result-file") g_resultFile = args[i + 1];
    }
    // 带结果文件时强制 JSON 发射：install/uninstall 的成败
    // 结果都经 OutJson 唯一出口，文件里留下的即
    // 最终裁定（含 error/message），App 据此呈现真实原因。
    if (!g_resultFile.empty() && !args.empty() &&
        (args[0] == L"install" || args[0] == L"uninstall" ||
         args[0] == L"doctor" || args[0] == L"endpoint-props" ||
         args[0] == L"endpoint-props-clear")) {
        asJson = true;
    }
    if (hasElevate && !IsAdmin()) {
        return RelaunchElevated(args);
    }

    if (args.empty()) {
        if (asJson) {
            OutJson(Json::Obj({{"error", Json::Str("help_requested")}}));
        } else {
            PrintHelp();
        }
        return 0;
    }
    const std::wstring verb = ToLowerW(args[0]);
    if (verb == L"-h" || verb == L"--help" || verb == L"help") {
        if (asJson) {
            OutJson(Json::Obj({{"error", Json::Str("help_requested")}}));
        } else {
            PrintHelp();
        }
        return 0;
    }

    auto optValue = [&](const std::wstring& flag) -> std::optional<std::wstring> {
        for (size_t i = 0; i + 1 < args.size(); ++i) {
            if (args[i] == flag) return args[i + 1];
        }
        return std::nullopt;
    };
    auto hasFlag = [&](const std::wstring& flag) {
        return std::find(args.begin(), args.end(), flag) != args.end();
    };

    if (verb == L"status") {
        std::optional<double> timeout;
        if (const auto v = optValue(L"--timeout")) {
            try {
                timeout = std::stod(*v);
            } catch (...) {
            }
        }
        return CmdStatus(asJson, timeout);
    }
    if (verb == L"verify-heartbeat") {
        double timeout = 5;
        if (const auto v = optValue(L"--timeout")) {
            try {
                timeout = std::stod(*v);
            } catch (...) {
            }
        }
        const Heartbeat hb = ReadHeartbeat(timeout);
        if (asJson) {
            OutJson(HeartbeatJson(hb, false));
        } else {
            OutLine("心跳检测结果: alive=" +
                    std::string(hb.alive ? "true" : "false") +
                    " seq=" + std::to_string(hb.seq) +
                    " frames=" + std::to_string(hb.frames));
        }
        return 0;
    }
    if (verb == L"testenv-on" || verb == L"testenv-off") {
        if (!IsAdmin()) {
            OutLine("FATAL: 需要管理员权限");
            return 1;
        }
        const bool on = verb == L"testenv-on";
        // 关 testenv 前先看现值（第九轮）：仍有端点挂载时关掉
        // 它，受保护 audiodg 立即拒载未签名 APO、整机无声——
        // 拒绝执行并如实报错；确需强制关闭加 --force。
        if (!on && !hasFlag(L"--force")) {
            const auto still = ScanLiveAttached();
            if (!still.empty()) {
                const std::string msg =
                    "仍有 " + std::to_string(still.size()) +
                    " 个端点挂载 AuraAPO，拒绝关闭未签名加载环境"
                    "（先卸载，或加 --force 强制关闭）";
                if (asJson) {
                    OutJson(Json::Obj({
                        {"ok", Json::Bool(false)},
                        {"error", Json::Str("still_attached")},
                        {"message", Json::Str(msg)},
                    }));
                } else {
                    OutLine("FATAL: " + msg);
                }
                return 1;
            }
        }
        if (on) {
            RegWrite(HKEY_LOCAL_MACHINE, kTestEnvKey, kTestEnvVal, RegDword(1));
        } else {
            HKEY k = nullptr;
            if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, kTestEnvKey, 0,
                              KEY_SET_VALUE, &k) == ERROR_SUCCESS) {
                RegDeleteValueW(k, kTestEnvVal);
                RegCloseKey(k);
            }
        }
        RestartAudio();
        if (asJson) {
            OutJson(Json::Obj({
                {"ok", Json::Bool(true)},
                {"DisableProtectedAudioDG", Json::Num(on ? 1 : 0)},
            }));
        } else {
            OutLine(on ? "已启用未签名驱动加载环境 (DisableProtectedAudioDG=1)"
                       : "已恢复签名驱动保护策略");
        }
        return 0;
    }
    if (verb == L"doctor") {
        return CmdDoctor(hasFlag(L"--fix"), asJson);
    }
    if (verb == L"endpoint-props") {
        if (args.size() < 4) {
            OutLine("usage: apo_config endpoint-props <endpoint-substr> <mode:0|1|keep|clear> <fill:0|1|keep|clear> [--elevate]");
            return 2;
        }
        return CmdEndpointProps(args[1], false, args[2], args[3]);
    }
    if (verb == L"endpoint-props-clear") {
        if (args.size() < 2) {
            OutLine("usage: apo_config endpoint-props-clear <endpoint-substr> [--elevate]");
            return 2;
        }
        return CmdEndpointProps(args[1], true, L"keep", L"keep");
    }
    if (verb == L"install") {
        if (args.size() < 2 || args[1].rfind(L"--", 0) == 0) {
            // 早期参数错误也走结果文件通道（细审 R-C L-1）：
            // 此前只 OutLine 纯文本，带 result-file 的 App
            // 调用读不到任何裁定（App 恒传 --yes+端点，此修
            // 主要保 CLI/通道一致性）。
            if (asJson) {
                OutJson(Json::Obj({
                    {"ok", Json::Bool(false)},
                    {"error", Json::Str("missing_endpoint")},
                    {"message", Json::Str("用法: apo_config install <端点名子串> [--mode sfx-efx|composite|sfx-only] [--only pre|post] [--yes] [--force] [--json]")},
                }));
            } else {
                OutLine("用法: apo_config install <端点名子串> [--mode sfx-efx|composite|sfx-only] [--only pre|post] [--yes] [--force] [--json]");
            }
            return 2;
        }
        if (!hasFlag(L"--yes")) {
            if (asJson) {
                OutJson(Json::Obj({
                    {"ok", Json::Bool(false)},
                    {"error", Json::Str("confirmation_required")},
                    {"message", Json::Str("修改底层驱动配置需提供 --yes 确认参数")},
                }));
            } else {
                OutLine("FATAL: 修改底层驱动配置需提供 --yes 确认参数");
            }
            return 1;
        }
        std::wstring mode = L"sfx-efx";
        if (const auto v = optValue(L"--mode")) {
            mode = *v;
        } else if (hasFlag(L"--composite")) {
            mode = L"composite";
        }
        apoplan::Only onlyReq = apoplan::Only::None;
        if (const auto v = optValue(L"--only")) {
            if (*v == L"pre") {
                onlyReq = apoplan::Only::Pre;
            } else if (*v == L"post") {
                onlyReq = apoplan::Only::Post;
            } else {
                if (asJson) {
                    OutJson(Json::Obj({
                        {"ok", Json::Bool(false)},
                        {"error", Json::Str("invalid_only")},
                        {"message", Json::Str("--only 只接受 pre 或 post")},
                    }));
                } else {
                    OutLine("FATAL: --only 只接受 pre 或 post");
                }
                return 2;
            }
        }
        std::wstring propsMode, propsFill;
        for (size_t i = 2; i + 2 < args.size(); i++) {
            if (args[i] == L"--props") {
                propsMode = args[i + 1];
                propsFill = args[i + 2];
            }
        }
        return CmdInstall(args[1], mode, hasFlag(L"--force"), asJson,
                          onlyReq, propsMode, propsFill);
    }
    if (verb == L"uninstall") {
        if (!hasFlag(L"--yes")) {
            if (asJson) {
                OutJson(Json::Obj({
                    {"ok", Json::Bool(false)},
                    {"error", Json::Str("confirmation_required")},
                    {"message", Json::Str("卸载底层驱动配置需提供 --yes 确认参数")},
                }));
            } else {
                OutLine("FATAL: 卸载底层驱动配置需提供 --yes 确认参数");
            }
            return 1;
        }
        std::wstring target;
        if (args.size() > 1 && args[1].rfind(L"--", 0) != 0) target = args[1];
        return CmdUninstall(target, asJson);
    }

    if (asJson) {
        OutJson(Json::Obj({
            {"ok", Json::Bool(false)},
            {"error", Json::Str("unknown_command")},
            {"message", Json::Str("未知子命令: " + WideToUtf8(args[0]))},
        }));
    } else {
        OutLine("未知子命令: " + WideToUtf8(args[0]));
    }
    return 2;
}
