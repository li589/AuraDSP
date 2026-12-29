// bootstrapper.cpp — AuraDSP Setup bootstrapper shell.
//
// Role (implementation design: docs/20-执行/Windows安装程序与打包脚本
// 实施设计-2026-11-06.md §2/§3): this PE is the body of the single-file
// AuraDSP-Setup-x64-v<ver>.exe. Appended after it are ZIP-W (wizard
// runtime, ZIP-STORED only) and ZIP-P (product payload, deflate),
// followed by an 80-byte footer:
//
//   magic(8) "AURASTP1" | fmtVer u32 | flags u32 |
//   offW u64 | lenW u64 | offP u64 | lenP u64 | sha256P(32)
//
// The shell verifies the payload SHA256 (BCrypt), extracts ZIP-W with
// a hand-rolled stored-only ZIP reader (zero third-party code in the
// first link of the trust chain), then launches the Flutter wizard
// with the payload location as arguments and exits. All install /
// uninstall logic lives in the wizard (Dart), not here.

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <shellapi.h>
#include <bcrypt.h>
#include <wincrypt.h>
#include <wintrust.h>
#include <softpub.h>
#include <shlobj.h>
#include <sddl.h>
#include <aclapi.h>

#include <trusted_publisher.h>

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <iterator>
#include <string>
#include <vector>

namespace {

constexpr char kFooterMagic[8] = {'A', 'U', 'R', 'A', 'S', 'T', 'P', '1'};
constexpr std::uint64_t kFooterSize = 80;
constexpr std::uint64_t kMaxWizardBytes = 512ull << 20;   // sanity cap
constexpr std::uint64_t kMaxPayloadBytes = 4ull << 30;    // sanity cap

bool HasSilentFlag(const wchar_t* cmdLine) {
    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(cmdLine, &argc);
    if (!argv) return false;
    bool silent = false;
    for (int i = 1; i < argc; ++i) {
        if (wcscmp(argv[i], L"--silent") == 0 ||
            wcscmp(argv[i], L"/silent") == 0 ||
            wcscmp(argv[i], L"/S") == 0) {
            silent = true;
            break;
        }
    }
    LocalFree(argv);
    return silent;
}

int Fail(const wchar_t* msg) {
    // INS-51：静默/无人值守失败不弹模态框（会挂死），直接返回失败码。
    if (!HasSilentFlag(GetCommandLineW())) {
        MessageBoxW(nullptr, msg, L"AuraDSP Setup", MB_OK | MB_ICONERROR);
    }
    return 1;
}

std::uint32_t Rd32(const std::uint8_t* p) {
    return (std::uint32_t)p[0] | ((std::uint32_t)p[1] << 8) |
           ((std::uint32_t)p[2] << 16) | ((std::uint32_t)p[3] << 24);
}
std::uint64_t Rd64(const std::uint8_t* p) {
    return (std::uint64_t)Rd32(p) | ((std::uint64_t)Rd32(p + 4) << 32);
}
std::uint16_t Rd16(const std::uint8_t* p) {
    return (std::uint16_t)(p[0] | (p[1] << 8));
}

bool ReadExact(HANDLE h, std::uint64_t off, void* buf, DWORD len) {
    LARGE_INTEGER pos;
    pos.QuadPart = (LONGLONG)off;
    if (!SetFilePointerEx(h, pos, nullptr, FILE_BEGIN)) return false;
    auto* p = (std::uint8_t*)buf;
    DWORD done = 0;
    while (done < len) {
        DWORD got = 0;
        if (!ReadFile(h, p + done, len - done, &got, nullptr) || got == 0)
            return false;
        done += got;
    }
    return true;
}

// Authenticode appends the PE certificate table after the package footer.
// Return the file offset where the signed image's original footer remains.
bool FindFooterOffset(HANDLE h, std::uint64_t fileSize,
                      std::uint64_t* footerOffset) {
    std::uint8_t dos[64];
    if (fileSize < kFooterSize) return false;
    *footerOffset = fileSize - kFooterSize;
    if (!ReadExact(h, 0, dos, sizeof(dos)) || dos[0] != 'M' || dos[1] != 'Z')
        return true;
    std::uint32_t peOff = Rd32(dos + 0x3c);
    std::uint8_t coff[24];
    if ((std::uint64_t)peOff + sizeof(coff) > fileSize ||
        !ReadExact(h, peOff, coff, sizeof(coff)) ||
        memcmp(coff, "PE\0\0", 4) != 0)
        return true;
    std::uint16_t optSize = Rd16(coff + 20);
    std::vector<std::uint8_t> opt(optSize);
    if (optSize < 2 || (std::uint64_t)peOff + sizeof(coff) + optSize > fileSize ||
        !ReadExact(h, (std::uint64_t)peOff + sizeof(coff), opt.data(), optSize))
        return false;
    std::uint16_t magic = Rd16(opt.data());
    std::size_t dirsOff = magic == 0x20b ? 112 : magic == 0x10b ? 96 : 0;
    if (!dirsOff || optSize < dirsOff + 40) return false;
    std::uint32_t certOff = Rd32(opt.data() + dirsOff + 32);
    std::uint32_t certSize = Rd32(opt.data() + dirsOff + 36);
    if (certOff && certSize) {
        if ((std::uint64_t)certOff + certSize != fileSize ||
            certOff < kFooterSize)
            return false;
        std::uint64_t scanStart = certOff > kFooterSize + 7
            ? (std::uint64_t)certOff - kFooterSize - 7 : 0;
        std::size_t scanLen = (std::size_t)((std::uint64_t)certOff - scanStart);
        std::vector<std::uint8_t> prefix(scanLen);
        if (!ReadExact(h, scanStart, prefix.data(), (DWORD)scanLen)) return false;
        bool found = false;
        for (std::size_t i = scanLen >= kFooterSize ? scanLen - (std::size_t)kFooterSize : 0;
             ; --i) {
            if (i + kFooterSize <= scanLen &&
                memcmp(prefix.data() + i, kFooterMagic, sizeof(kFooterMagic)) == 0 &&
                scanLen - (i + (std::size_t)kFooterSize) <= 7) {
                *footerOffset = scanStart + i;
                found = true;
                break;
            }
            if (i == 0) break;
        }
        if (!found) return false;
    } else {
        *footerOffset = fileSize - kFooterSize;
    }
    return true;
}

// Streaming SHA256 over a file range, via BCrypt.
bool Sha256Range(HANDLE h, std::uint64_t off, std::uint64_t len,
                 std::uint8_t out[32]) {
    BCRYPT_ALG_HANDLE alg = nullptr;
    BCRYPT_HASH_HANDLE hash = nullptr;
    DWORD objLen = 0, cb = 0;
    std::vector<std::uint8_t> obj;
    bool ok = false;
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, nullptr,
                                    0) < 0)
        return false;
    if (BCryptGetProperty(alg, BCRYPT_OBJECT_LENGTH, (PUCHAR)&objLen,
                          sizeof(objLen), &cb, 0) >= 0) {
        obj.resize(objLen);
        if (BCryptCreateHash(alg, &hash, obj.data(), objLen, nullptr, 0,
                             0) >= 0) {
            ok = true;
            std::vector<std::uint8_t> chunk(1 << 20);
            std::uint64_t left = len;
            std::uint64_t cur = off;
            while (ok && left > 0) {
                DWORD want = (DWORD)std::min<std::uint64_t>(left, chunk.size());
                if (!ReadExact(h, cur, chunk.data(), want) ||
                    BCryptHashData(hash, chunk.data(), want, 0) < 0) {
                    ok = false;
                    break;
                }
                cur += want;
                left -= want;
            }
            if (ok && BCryptFinishHash(hash, out, 32, 0) < 0) ok = false;
        }
    }
    if (hash) BCryptDestroyHash(hash);
    if (alg) BCryptCloseAlgorithmProvider(alg, 0);
    return ok;
}

int HexValue(wchar_t c) {
    if (c >= L'0' && c <= L'9') return c - L'0';
    if (c >= L'a' && c <= L'f') return c - L'a' + 10;
    if (c >= L'A' && c <= L'F') return c - L'A' + 10;
    return -1;
}

bool ParseSha256(const std::wstring& text, std::uint8_t out[32]) {
    if (text.size() != 64) return false;
    for (int i = 0; i < 32; ++i) {
        int hi = HexValue(text[2 * i]), lo = HexValue(text[2 * i + 1]);
        if (hi < 0 || lo < 0) return false;
        out[i] = (std::uint8_t)((hi << 4) | lo);
    }
    return true;
}

std::wstring Sha256Hex(const std::uint8_t sha[32]) {
    static const wchar_t* kHex = L"0123456789abcdef";
    std::wstring out(64, L'0');
    for (int i = 0; i < 32; ++i) {
        out[2 * i] = kHex[sha[i] >> 4];
        out[2 * i + 1] = kHex[sha[i] & 15];
    }
    return out;
}

struct ElevationArgs {
    bool resume = false;
    bool externalSession = false;
    // Parsed from individual argv entries, never from a substring of the
    // raw command tail: --uninstall-dir is not an uninstall request.
    bool uninstallRequested = false;
    std::wstring resumeSession;
    std::wstring expectedSha;
    std::wstring resumeOptionsSha;
    std::wstring forwarded;
};

// Parse only the elevated-resume channel. The normal path retains its legacy
// forwarding behavior; the elevated path forwards a small allowlist and never
// trusts caller-supplied setup/session/payload locations.
bool ParseElevationArgs(ElevationArgs* out) {
    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv) return false;
    for (int i = 1; i < argc; ++i) {
        std::wstring a = argv[i];
        auto value = [&](std::wstring* dst) {
            if (i + 1 >= argc) return false;
            *dst = argv[++i];
            return true;
        };
        if (a == L"--elevated-resume") {
            out->resume = true;
            value(&out->resumeSession);
        } else if (a == L"--payload-sha256") {
            value(&out->expectedSha);
        } else if (a == L"--resume-options-sha256") {
            value(&out->resumeOptionsSha);
        } else if (a == L"--protected-session" || a == L"--session-dir") {
            out->externalSession = true;
            if (i + 1 < argc) ++i;
        } else if (a == L"--setup-exe" || a == L"--payload-off" ||
                   a == L"--payload-len" || a == L"--resume-options" ||
                   a == L"--uninstall-dir") {
            // These values are not forwarded through the elevated allowlist;
            // skip them so a value that happens to look like a flag cannot
            // affect the local uninstall decision.
            if (i + 1 < argc) ++i;
        } else if (a == L"--uninstall") {
            out->uninstallRequested = true;
            out->forwarded += L" " + a;
        } else if (a == L"--auto-uninstall") {
            out->uninstallRequested = true;
            out->forwarded += L" " + a;
        } else if (a == L"--auto-start" || a == L"--keep-data" ||
                   a == L"--no-keep-data" || a == L"--silent" ||
                   a == L"/silent" || a == L"/S") {
            out->forwarded += L" " + a;
        } else if (a == L"--mode") {
            if (i + 1 < argc &&
                std::wstring(argv[i + 1]) == L"uninstall") {
                out->uninstallRequested = true;
                out->forwarded += L" --mode uninstall";
                ++i;
            }
            // As before, explicit install/invalid values are not added to
            // the elevated allowlist and the following token is reprocessed.
        }
    }
    LocalFree(argv);
    return !out->resume || !out->resumeSession.empty();
}

bool IsProcessElevated() {
#ifdef AURADSP_SETUP_TEST_HARNESS
    return true;
#else
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return false;
    TOKEN_ELEVATION elevation{};
    DWORD size = 0;
    bool ok = GetTokenInformation(token, TokenElevation, &elevation,
                                  sizeof(elevation), &size) &&
              elevation.TokenIsElevated != 0;
    CloseHandle(token);
    return ok;
#endif
}

bool VerifyTrustedPublisher(const std::wstring& path, HANDLE file) {
#if defined(AURADSP_SETUP_UNSIGNED_TEST_ONLY) || defined(AURADSP_SETUP_SKIP_SIGNATURE_CHECK)
    (void)path;
    (void)file;
    return true;
#else
    WINTRUST_FILE_INFO fileInfo{};
    fileInfo.cbStruct = sizeof(fileInfo);
    fileInfo.pcwszFilePath = path.c_str();
    fileInfo.hFile = file;
    WINTRUST_DATA trust{};
    trust.cbStruct = sizeof(trust);
    trust.dwUIChoice = WTD_UI_NONE;
    /* INS-11（2026-11-30 登记，用户裁定：暂时关闭并登记）：吊销检查
     * 显式关闭——安装场景须支持离线/内网分发，在线吊销查询（OCSP/CRL）
     * 在断网环境会误杀合法包。当前信任锚是签名有效性 + 下方签名者
     * 指纹 pin（kExpectedSignerThumbprint），吊销兜底依赖 pin 轮换：
     * 证书被吊销时必须同步更换 pin 并重发引导壳，否则吊销形同虚设。
     * 重新开启的条件：发行改走可联网验证的渠道，或引入离线 CRL 随包
     * 分发时，在此改 WTD_REVOKE_WHOLECHAIN 并补吊销态回归测试。 */
    trust.fdwRevocationChecks = WTD_REVOKE_NONE;
    trust.dwUnionChoice = WTD_CHOICE_FILE;
    trust.pFile = &fileInfo;
    trust.dwStateAction = WTD_STATEACTION_VERIFY;
    trust.dwProvFlags = WTD_REVOCATION_CHECK_NONE;  // 同上 INS-11 登记
    GUID policy = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    LONG status = WinVerifyTrust(nullptr, &policy, &trust);
    trust.dwStateAction = WTD_STATEACTION_CLOSE;
    WinVerifyTrust(nullptr, &policy, &trust);
    if (status != ERROR_SUCCESS) return false;

    HCERTSTORE store = nullptr;
    HCRYPTMSG message = nullptr;
    bool ok = CryptQueryObject(CERT_QUERY_OBJECT_FILE, path.c_str(),
        CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED |
            CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED,
        CERT_QUERY_FORMAT_FLAG_BINARY, 0, nullptr, nullptr, nullptr,
        &store, &message, nullptr) != 0;
    PCCERT_CONTEXT signer = nullptr;
    DWORD signerCount = 0;
    DWORD signerCountSize = sizeof(signerCount);
    std::vector<std::uint8_t> certIdBytes;
    if (ok && (!CryptMsgGetParam(message, CMSG_SIGNER_COUNT_PARAM, 0,
                                 &signerCount, &signerCountSize) ||
               signerCount != 1)) {
        ok = false;
    }
    if (ok) {
        DWORD certIdSize = 0;
        if (!CryptMsgGetParam(message, CMSG_SIGNER_CERT_ID_PARAM, 0,
                              nullptr, &certIdSize)) {
            ok = false;
        } else {
            certIdBytes.resize(certIdSize);
            if (!CryptMsgGetParam(message, CMSG_SIGNER_CERT_ID_PARAM, 0,
                                  certIdBytes.data(), &certIdSize)) {
                ok = false;
            } else {
                signer = CertFindCertificateInStore(store,
                    X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, 0,
                    CERT_FIND_CERT_ID, certIdBytes.data(), nullptr);
            }
        }
    }
    std::uint8_t thumb[20];
    DWORD thumbLen = sizeof(thumb);
    if (signer && !CryptHashCertificate(0, CALG_SHA1, 0,
            signer->pbCertEncoded, signer->cbCertEncoded, thumb, &thumbLen))
        ok = false;
    if (ok && signer) {
        std::uint8_t expected[20];
        std::wstring pin = AURADSP_TRUSTED_PUBLISHER_THUMBPRINT;
        if (pin.size() != 40) {
            ok = false;
        } else {
            for (int i = 0; i < 20; ++i) {
                int hi = HexValue(pin[2 * i]), lo = HexValue(pin[2 * i + 1]);
                if (hi < 0 || lo < 0) {
                    ok = false;
                    break;
                }
                expected[i] = (std::uint8_t)((hi << 4) | lo);
            }
            if (ok && memcmp(thumb, expected, 20) != 0) ok = false;
        }
    } else {
        ok = false;
    }
    if (signer) CertFreeCertificateContext(signer);
    if (message) CryptMsgClose(message);
    if (store) CertCloseStore(store, 0);
    return ok;
#endif
}

bool EnsureDir(const std::wstring& path);
bool NormalizePath(const std::wstring& in, std::wstring* out);

// Semantic ACL validation. SDDL text is a serialization format: the same ACL
// can round-trip differently across Windows versions (FA -> 0x1f01ff, SID
// abbreviations vs raw S-1-..., ACE flags, inheritance). Comparing raw SDDL
// strings produced false "owner/DACL mismatch" failures on real machines.
// Validate the security descriptor structurally instead:
//   owner = SYSTEM or BUILTIN\Administrators
//   DACL  = protected, exactly two ACCESS_ALLOWED ACEs (FILE_ALL_ACCESS)
//           for SYSTEM and BUILTIN\Administrators, no foreign/inherited ACE.
bool SidEqualsWellKnown(PSID sid, SID_IDENTIFIER_AUTHORITY authority,
                        DWORD subAuthorityCount, const DWORD* subAuthorities) {
    if (!sid || !IsValidSid(sid)) return false;
    PSID wellKnown = nullptr;
    if (!AllocateAndInitializeSid(&authority, (BYTE)subAuthorityCount,
            subAuthorities[0], subAuthorities[1], subAuthorities[2],
            subAuthorities[3], subAuthorities[4], subAuthorities[5],
            subAuthorities[6], subAuthorities[7], &wellKnown))
        return false;
    bool equal = EqualSid(sid, wellKnown) != FALSE;
    FreeSid(wellKnown);
    return equal;
}

bool IsSystemSid(PSID sid) {
    SID_IDENTIFIER_AUTHORITY nt = SECURITY_NT_AUTHORITY;
    DWORD sub[8] = {SECURITY_LOCAL_SYSTEM_RID, 0, 0, 0, 0, 0, 0, 0};
    return SidEqualsWellKnown(sid, nt, 1, sub);
}

bool IsAdminSid(PSID sid) {
    SID_IDENTIFIER_AUTHORITY nt = SECURITY_NT_AUTHORITY;
    DWORD sub[8] = {SECURITY_BUILTIN_DOMAIN_RID, DOMAIN_ALIAS_RID_ADMINS,
                    0, 0, 0, 0, 0, 0};
    return SidEqualsWellKnown(sid, nt, 2, sub);
}

bool IsTrustedProtectedDescriptor(PSECURITY_DESCRIPTOR sd) {
    if (!sd) return false;
    PSID owner = nullptr;
    BOOL ownerDefaulted = FALSE;
    if (!GetSecurityDescriptorOwner(sd, &owner, &ownerDefaulted) || !owner ||
        (!IsSystemSid(owner) && !IsAdminSid(owner)))
        return false;

    PACL dacl = nullptr;
    BOOL daclPresent = FALSE, daclDefaulted = FALSE;
    if (!GetSecurityDescriptorDacl(sd, &daclPresent, &dacl, &daclDefaulted) ||
        !daclPresent || !dacl)
        return false;
    SECURITY_DESCRIPTOR_CONTROL control = 0;
    DWORD revision = 0;
    if (!GetSecurityDescriptorControl(sd, &control, &revision) ||
        !(control & SE_DACL_PROTECTED))
        return false;
    if (dacl->AceCount != 2) return false;

    bool sawSystem = false, sawAdmin = false;
    const BYTE allowedInherit =
        OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE | INHERIT_ONLY_ACE;
    for (WORD i = 0; i < dacl->AceCount; ++i) {
        PACE_HEADER header = nullptr;
        if (!GetAce(dacl, i, reinterpret_cast<LPVOID*>(&header)) || !header)
            return false;
        if (header->AceType != ACCESS_ALLOWED_ACE_TYPE ||
            (header->AceFlags & ~allowedInherit) != 0)
            return false;
        auto* ace = reinterpret_cast<PACCESS_ALLOWED_ACE>(header);
        if (ace->Mask != FILE_ALL_ACCESS) return false;
        PSID aceSid = reinterpret_cast<PSID>(&ace->SidStart);
        if (IsSystemSid(aceSid)) sawSystem = true;
        else if (IsAdminSid(aceSid)) sawAdmin = true;
        else return false;
    }
    return sawSystem && sawAdmin;
}

// Inspect the final object behind a directory handle, not just its path.
enum class ProtectedDirectoryFailure {
    none,
    descriptor,
    owner_or_dacl,
    set_security,
    open,
    attributes,
    security_info,
    security_text,
    final_path,
    path_mismatch,
};

const wchar_t* ProtectedDirectoryFailureName(ProtectedDirectoryFailure failure) {
    switch (failure) {
    case ProtectedDirectoryFailure::descriptor: return L"build security descriptor";
    case ProtectedDirectoryFailure::owner_or_dacl: return L"owner/DACL mismatch";
    case ProtectedDirectoryFailure::set_security: return L"set owner/DACL";
    case ProtectedDirectoryFailure::open: return L"open directory";
    case ProtectedDirectoryFailure::attributes: return L"directory attributes/reparse";
    case ProtectedDirectoryFailure::security_info: return L"read owner/DACL";
    case ProtectedDirectoryFailure::security_text: return L"format owner/DACL";
    case ProtectedDirectoryFailure::final_path: return L"resolve final path";
    case ProtectedDirectoryFailure::path_mismatch: return L"final path mismatch";
    default: return L"none";
    }
}

bool ValidateProtectedDirectory(const std::wstring& path, std::wstring* finalPath,
                               ProtectedDirectoryFailure* failure = nullptr,
                               DWORD* error = nullptr) {
    if (failure) *failure = ProtectedDirectoryFailure::none;
    if (error) *error = ERROR_SUCCESS;
    HANDLE dir = CreateFileW(path.c_str(), READ_CONTROL | FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
        OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr);
    if (dir == INVALID_HANDLE_VALUE) {
        if (failure) *failure = ProtectedDirectoryFailure::open;
        if (error) *error = GetLastError();
        return false;
    }
    bool ok = false;
    PSECURITY_DESCRIPTOR sd = nullptr;
    LPWSTR sddl = nullptr;
    do {
        FILE_ATTRIBUTE_TAG_INFO tag{};
        if (!GetFileInformationByHandleEx(dir, FileAttributeTagInfo, &tag,
                                          sizeof(tag))) {
            if (failure) *failure = ProtectedDirectoryFailure::attributes;
            if (error) *error = GetLastError();
            break;
        }
        if (!(tag.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
            (tag.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
            if (failure) *failure = ProtectedDirectoryFailure::attributes;
            break;
        }
        DWORD status = GetSecurityInfo(dir, SE_FILE_OBJECT,
                OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                nullptr, nullptr, nullptr, nullptr, &sd);
        if (status != ERROR_SUCCESS) {
            if (failure) *failure = ProtectedDirectoryFailure::security_info;
            if (error) *error = status;
            break;
        }
        // Semantic ACL validation, independent of SDDL serialization format.
        if (!IsTrustedProtectedDescriptor(sd)) {
            if (ConvertSecurityDescriptorToStringSecurityDescriptorW(sd,
                    SDDL_REVISION_1,
                    OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                    &sddl, nullptr) && sddl) {
                OutputDebugStringW(L"AuraDSP protected ACL mismatch: ");
                OutputDebugStringW(sddl);
                OutputDebugStringW(L"\n");
            }
            if (failure) *failure = ProtectedDirectoryFailure::owner_or_dacl;
            break;
        }
        std::wstring final(32768, L'\0');
        DWORD len = GetFinalPathNameByHandleW(dir, final.data(),
                                               (DWORD)final.size(), 0);
        if (len == 0 || len >= final.size()) {
            if (failure) *failure = ProtectedDirectoryFailure::final_path;
            if (error) *error = len == 0 ? GetLastError() : ERROR_INSUFFICIENT_BUFFER;
            break;
        }
        final.resize(len);
        if (final.compare(0, 4, L"\\\\?\\") != 0) break;
        final.erase(0, 4);
        std::wstring normalized;
        if (!NormalizePath(path, &normalized) ||
            _wcsicmp(final.c_str(), normalized.c_str()) != 0) {
            if (failure) *failure = ProtectedDirectoryFailure::path_mismatch;
            if (error && *error == ERROR_SUCCESS) *error = GetLastError();
            break;
        }
        if (finalPath) *finalPath = final;
        ok = true;
    } while (false);
    if (sddl) LocalFree(sddl);
    if (sd) LocalFree(sd);
    CloseHandle(dir);
    return ok;
}

bool CreateProtectedDirectory(const std::wstring& path,
                              const std::wstring& templateDir) {
    // INS-48（2026-12-28）：创建时即带受保护 DACL（D:P SY/BA），不再先建
    // 默认 ACL 目录再事后补 DACL。SD 不写 O:BA，避免普通提权令牌在创建
    // 阶段因 SeTakeOwnershipPrivilege 缺失报 ERROR_PRIVILEGE_NOT_HELD；
    // 所有者随后由 ApplyProtectedDacl 的 SetNamedSecurityInfoW 改为 BA。
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
            L"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)", SDDL_REVISION_1,
            &sd, nullptr)) {
        return false;
    }
    SECURITY_ATTRIBUTES sa{};
    sa.nLength = sizeof(sa);
    sa.lpSecurityDescriptor = sd;
    sa.bInheritHandle = FALSE;
    const BOOL ok = CreateDirectoryExW(templateDir.c_str(), path.c_str(), &sa);
    LocalFree(sd);
    return ok != FALSE;
}

bool ApplyProtectedDacl(const std::wstring& path,
                        ProtectedDirectoryFailure* failure = nullptr,
                        DWORD* error = nullptr) {
    if (failure) *failure = ProtectedDirectoryFailure::none;
    if (error) *error = ERROR_SUCCESS;
    // Directory creation assigns the current token user as owner. The
    // protected-directory validator intentionally accepts only SYSTEM or the
    // Administrators group, so set the owner explicitly along with the
    // protected DACL. Without this, a first-run elevated setup creates a
    // directory that it immediately rejects on its own validation pass.
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
            L"O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)", SDDL_REVISION_1,
            &sd, nullptr)) {
        if (failure) *failure = ProtectedDirectoryFailure::descriptor;
        if (error) *error = GetLastError();
        return false;
    }
    PSID owner = nullptr;
    PACL dacl = nullptr;
    BOOL ownerDefaulted = FALSE, present = FALSE, defaulted = FALSE;
    bool descriptorOk =
        GetSecurityDescriptorOwner(sd, &owner, &ownerDefaulted) && owner &&
        GetSecurityDescriptorDacl(sd, &present, &dacl, &defaulted) &&
        present && dacl;
    if (!descriptorOk) {
        if (failure) *failure = ProtectedDirectoryFailure::owner_or_dacl;
        if (error) *error = GetLastError();
        LocalFree(sd);
        return false;
    }
    DWORD status = SetNamedSecurityInfoW((LPWSTR)path.c_str(), SE_FILE_OBJECT,
        OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION |
            PROTECTED_DACL_SECURITY_INFORMATION,
        owner, nullptr, dacl, nullptr);
    LocalFree(sd);
    if (status != ERROR_SUCCESS) {
        if (failure) *failure = ProtectedDirectoryFailure::set_security;
        if (error) *error = status;
        return false;
    }
    return true;
}

enum class ProtectedSessionFailure {
    none,
    program_data,
    root_create,
    root_secure,
    root_validate,
    session_create,
    session_secure,
    session_validate,
};

const wchar_t* ProtectedSessionFailureName(ProtectedSessionFailure failure) {
    switch (failure) {
    case ProtectedSessionFailure::program_data: return L"resolve ProgramData";
    case ProtectedSessionFailure::root_create: return L"create protected root";
    case ProtectedSessionFailure::root_secure: return L"secure protected root";
    case ProtectedSessionFailure::root_validate: return L"validate protected root";
    case ProtectedSessionFailure::session_create: return L"create session directory";
    case ProtectedSessionFailure::session_secure: return L"secure session directory";
    case ProtectedSessionFailure::session_validate: return L"validate session directory";
    default: return L"unknown";
    }
}

void DeleteTreeBestEffort(const std::wstring& dir);
void DeleteProtectedSession(const std::wstring& session);

bool CreateProtectedSession(const std::wstring& tag, std::wstring* out,
                            ProtectedSessionFailure* failure = nullptr,
                            const wchar_t** detail = nullptr,
                            DWORD* error = nullptr) {
    if (failure) *failure = ProtectedSessionFailure::none;
    if (detail) *detail = L"none";
    if (error) *error = ERROR_SUCCESS;
    auto fail = [&](ProtectedSessionFailure where, const wchar_t* why,
                    DWORD code) {
        if (failure) *failure = where;
        if (detail) *detail = why;
        if (error) *error = code;
        return false;
    };
    wchar_t programData[MAX_PATH];
    const HRESULT hr = SHGetFolderPathW(nullptr, CSIDL_COMMON_APPDATA, nullptr,
                                        0, programData);
    if (FAILED(hr))
        return fail(ProtectedSessionFailure::program_data,
                    L"SHGetFolderPathW", static_cast<DWORD>(hr));
    std::uint8_t random[16];
    if (BCryptGenRandom(nullptr, random, sizeof(random),
                        BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0)
        return fail(ProtectedSessionFailure::root_create, L"BCryptGenRandom",
                    GetLastError());
    static const wchar_t* kHex = L"0123456789abcdef";
    std::wstring nonce(32, L'0');
    for (size_t i = 0; i < sizeof(random); ++i) {
        nonce[2 * i] = kHex[random[i] >> 4];
        nonce[2 * i + 1] = kHex[random[i] & 15];
    }
    const std::wstring programDataRoot(programData);
    std::wstring base = programDataRoot + L"\\AuraDSP-Setup-" + nonce;
    if (!CreateProtectedDirectory(base, programDataRoot))
        return fail(ProtectedSessionFailure::root_create, L"CreateDirectoryExW",
                    GetLastError());
    ProtectedDirectoryFailure securityFailure;
    DWORD createCode = ERROR_SUCCESS;
    if (!ApplyProtectedDacl(base, &securityFailure, &createCode)) {
        DeleteTreeBestEffort(base);
        return fail(ProtectedSessionFailure::root_secure,
                    ProtectedDirectoryFailureName(securityFailure), createCode);
    }
    ProtectedDirectoryFailure validation;
    DWORD code = ERROR_SUCCESS;
    if (!ValidateProtectedDirectory(base, nullptr, &validation, &code)) {
        DeleteTreeBestEffort(base);
        return fail(ProtectedSessionFailure::root_validate,
                    ProtectedDirectoryFailureName(validation), code);
    }
    std::wstring session = base + L"\\" + tag + L"-" +
                           std::to_wstring(GetCurrentProcessId());
    if (!CreateProtectedDirectory(session, base)) {
        DeleteTreeBestEffort(base);
        return fail(ProtectedSessionFailure::session_create, L"CreateDirectoryExW",
                    GetLastError());
    }
    ProtectedDirectoryFailure sessionSecurityFailure;
    code = ERROR_SUCCESS;
    if (!ApplyProtectedDacl(session, &sessionSecurityFailure, &code)) {
        DeleteTreeBestEffort(base);
        return fail(ProtectedSessionFailure::session_secure,
                    ProtectedDirectoryFailureName(sessionSecurityFailure), code);
    }
    std::wstring finalSession;
    validation = ProtectedDirectoryFailure::none;
    code = ERROR_SUCCESS;
    if (!ValidateProtectedDirectory(session, &finalSession, &validation, &code)) {
        DeleteTreeBestEffort(base);
        return fail(ProtectedSessionFailure::session_validate,
                    ProtectedDirectoryFailureName(validation), code);
    }
    *out = finalSession;
    return true;
}

bool EnsureDir(const std::wstring& path) {
    if (CreateDirectoryW(path.c_str(), nullptr)) return true;
    return GetLastError() == ERROR_ALREADY_EXISTS;
}

// Create all parent directories of filePath (which itself is not created).
bool EnsureParents(const std::wstring& filePath) {
    for (size_t i = 0; i < filePath.size(); ++i) {
        if (filePath[i] == L'\\') {
            std::wstring part = filePath.substr(0, i);
            if (!part.empty() && part.back() != L':' && !EnsureDir(part))
                return false;
        }
    }
    return true;
}

void DeleteTreeBestEffort(const std::wstring& dir) {
    WIN32_FIND_DATAW fd;
    HANDLE h = FindFirstFileW((dir + L"\\*").c_str(), &fd);
    if (h != INVALID_HANDLE_VALUE) {
        do {
            if (wcscmp(fd.cFileName, L".") == 0 ||
                wcscmp(fd.cFileName, L"..") == 0)
                continue;
            std::wstring p = dir + L"\\" + fd.cFileName;
            if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) &&
                !(fd.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
                DeleteTreeBestEffort(p);
                RemoveDirectoryW(p.c_str());
            } else if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
                RemoveDirectoryW(p.c_str());
            } else {
                SetFileAttributesW(p.c_str(), FILE_ATTRIBUTE_NORMAL);
                DeleteFileW(p.c_str());
            }
        } while (FindNextFileW(h, &fd));
        FindClose(h);
    }
    RemoveDirectoryW(dir.c_str());
}

void DeleteProtectedSession(const std::wstring& session) {
    if (session.empty()) return;
    DeleteTreeBestEffort(session);
    const size_t slash = session.find_last_of(L'\\');
    if (slash == std::wstring::npos) return;
    const std::wstring root = session.substr(0, slash);
    // The random root is normally exclusive, but never recursively delete it:
    // a concurrent session must remain untouched. RemoveDirectoryW succeeds
    // only when this root is empty and has no nested reparse redirection.
    RemoveDirectoryW(root.c_str());
}

void CleanupSession(const std::wstring& session, bool protectedSession) {
    if (protectedSession) DeleteProtectedSession(session);
    else DeleteTreeBestEffort(session);
}

// Validate a zip entry name and convert to a Windows relative path.
// Rejects absolute paths, drive letters, and ".." components.
bool SanitizeEntryName(const std::string& name, std::wstring* out) {
    if (name.empty() || name.front() == '/' || name.front() == '\\')
        return false;
    std::wstring wide;
    int need = MultiByteToWideChar(CP_UTF8, 0, name.data(),
                                   (int)name.size(), nullptr, 0);
    if (need <= 0) return false;
    wide.resize(need);
    MultiByteToWideChar(CP_UTF8, 0, name.data(), (int)name.size(),
                        wide.data(), need);
    for (auto& c : wide)
        if (c == L'/') c = L'\\';
    if (wide.size() >= 2 && wide[1] == L':') return false;
    size_t start = 0;
    while (start <= wide.size()) {
        size_t slash = wide.find(L'\\', start);
        std::wstring comp = wide.substr(
            start, slash == std::wstring::npos ? slash : slash - start);
        if (comp.empty() && slash != std::wstring::npos && start != 0)
            return false;
        // 2026-11-08 审计 F3：分量加固。':' 分量是 NTFS ADS / 相对
        // 盘符，一律拒；Win32 解析会剥除分量尾随的点与空格，故
        // ".. " 之形会归一成 ".."——按剥除后的形态判定 ".."/"."。
        if (comp.find(L':') != std::wstring::npos) return false;
        std::wstring stripped = comp;
        while (!stripped.empty() &&
               (stripped.back() == L'.' || stripped.back() == L' '))
            stripped.pop_back();
        if (stripped == L".." || stripped == L".") return false;
        if (slash == std::wstring::npos) break;
        start = slash + 1;
    }
    *out = wide;
    return true;
}

// Normalize an absolute path via GetFullPathNameW (lexical).
bool NormalizePath(const std::wstring& in, std::wstring* out) {
    DWORD need = GetFullPathNameW(in.c_str(), 0, nullptr, nullptr);
    if (need == 0) return false;
    std::wstring buf(need, L'\0');
    if (GetFullPathNameW(in.c_str(), need, buf.data(), nullptr) == 0)
        return false;
    buf.resize(std::wcslen(buf.c_str()));
    *out = buf;
    return true;
}

// Extract a ZIP-STORED archive held in memory into destDir.
bool ExtractStoredZip(const std::uint8_t* zip, size_t zipLen,
                      const std::wstring& destDir) {
    // 2026-11-08 审计 F3 第二道防线：destDir 先归一，逐条目把最终
    // 路径归一后复核仍在其内（分隔符感知），不单靠条目名净化。
    std::wstring destRoot;
    if (!NormalizePath(destDir, &destRoot)) return false;
    // Locate End Of Central Directory (comment length is 0 in our zips,
    // but scan the legal window anyway).
    size_t eocd = SIZE_MAX;
    size_t scan = zipLen < 65557 ? zipLen : 65557;
    for (size_t i = zipLen - scan; i + 22 <= zipLen; ++i) {
        if (Rd32(zip + i) == 0x06054b50) eocd = i;  // keep last match
    }
    if (eocd == SIZE_MAX) return false;
    std::uint32_t count = Rd16(zip + eocd + 10);
    size_t cd = Rd32(zip + eocd + 16);
    for (std::uint32_t n = 0; n < count; ++n) {
        if (cd + 46 > zipLen || Rd32(zip + cd) != 0x02014b50) return false;
        std::uint16_t method = Rd16(zip + cd + 10);
        std::uint32_t comp = Rd32(zip + cd + 20);
        std::uint32_t uncomp = Rd32(zip + cd + 24);
        std::uint16_t nameLen = Rd16(zip + cd + 28);
        std::uint16_t extraLen = Rd16(zip + cd + 30);
        std::uint16_t commentLen = Rd16(zip + cd + 32);
        std::uint32_t localOff = Rd32(zip + cd + 42);
        if (cd + 46 + nameLen + extraLen + commentLen > zipLen) return false;
        std::string name((const char*)zip + cd + 46, nameLen);
        cd += 46 + nameLen + extraLen + commentLen;
        if (method != 0 || comp != uncomp) return false;   // stored only
        if (comp == 0xFFFFFFFFu) return false;             // no ZIP64
        bool isDir = !name.empty() && name.back() == '/';
        std::wstring rel;
        if (!SanitizeEntryName(name, &rel)) return false;
        std::wstring target;
        if (!NormalizePath(destRoot + L"\\" + rel, &target)) return false;
        if (target.compare(0, destRoot.size(), destRoot) != 0 ||
            target.size() <= destRoot.size() ||
            target[destRoot.size()] != L'\\')
            return false;
        if (isDir) {
            if (!EnsureDir(target)) return false;
            continue;
        }
        if (localOff + 30 > zipLen || Rd32(zip + localOff) != 0x04034b50)
            return false;
        std::uint16_t lName = Rd16(zip + localOff + 26);
        std::uint16_t lExtra = Rd16(zip + localOff + 28);
        size_t dataOff = (size_t)localOff + 30 + lName + lExtra;
        if (dataOff + comp > zipLen) return false;
        if (!EnsureParents(target)) return false;
        HANDLE f = CreateFileW(target.c_str(), GENERIC_WRITE, 0, nullptr,
                               CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (f == INVALID_HANDLE_VALUE) return false;
        bool ok = true;
        size_t written = 0;
        while (written < comp) {
            DWORD chunk = (DWORD)std::min<size_t>(comp - written, 1 << 20);
            DWORD w = 0;
            if (!WriteFile(f, zip + dataOff + written, chunk, &w, nullptr) ||
                w != chunk) {
                ok = false;
                break;
            }
            written += w;
        }
        CloseHandle(f);
        if (!ok) return false;
    }
    return true;
}

// Everything after the first token (the exe path) of the command line.
std::wstring CommandLineTail(const wchar_t* cmd) {
    if (!cmd) return L"";
    const wchar_t* p = cmd;
    if (*p == L'"') {
        ++p;
        while (*p && *p != L'"') ++p;
        if (*p == L'"') ++p;
    } else {
        while (*p && *p != L' ' && *p != L'\t') ++p;
    }
    while (*p == L' ' || *p == L'\t') ++p;
    return std::wstring(p);
}

std::wstring BaseName(const std::wstring& path) {
    size_t slash = path.find_last_of(L"\\/");
    return slash == std::wstring::npos ? path : path.substr(slash + 1);
}

bool IEquals(const std::wstring& a, const wchar_t* b) {
    return _wcsicmp(a.c_str(), b) == 0;
}

// L-15: does the wizard command line already carry the exact token pair
// "--mode uninstall"? Only that pair makes the wizard's uninstall decision
// unambiguous on its own; "--mode install" or a bare "--mode" does not.
bool HasModeUninstall(const std::wstring& cmd) {
    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(cmd.c_str(), &argc);
    if (!argv) return false;
    // RV22-INS-01: 值位置的 "--mode uninstall"（如 --setup-exe 的值）
    // 不是模式声明，向导解析时会把它当值吞掉——扫描须按值选项语义跳过。
    static const wchar_t* kValueOptions[] = {
        L"--setup-exe", L"--payload-off", L"--payload-len",
        L"--payload-sha256", L"--session-dir", L"--protected-session",
        L"--resume-options", L"--uninstall-dir",
    };
    bool found = false;
    for (int i = 0; i + 1 < argc && !found; ++i) {
        bool isValueOption = false;
        for (const wchar_t* opt : kValueOptions)
            isValueOption = isValueOption || wcscmp(argv[i], opt) == 0;
        if (isValueOption) { ++i; continue; }
        found = wcscmp(argv[i], L"--mode") == 0 &&
                wcscmp(argv[i + 1], L"uninstall") == 0;
    }
    LocalFree(argv);
    return found;
}

// Copy the already verified Setup through its original read-only handle. The
// destination is a new fixed-name file inside the protected session; never
// reopen the replaceable source path for this handoff.
bool CopySetupImage(HANDLE source, std::uint64_t size,
                    const std::wstring& dest) {
    HANDLE out = CreateFileW(dest.c_str(), GENERIC_WRITE, 0, nullptr,
                             CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (out == INVALID_HANDLE_VALUE) return false;
    std::vector<std::uint8_t> chunk(1 << 20);
    std::uint64_t done = 0;
    bool ok = true;
    while (done < size) {
        DWORD want = (DWORD)std::min<std::uint64_t>(size - done, chunk.size());
        if (!ReadExact(source, done, chunk.data(), want)) {
            ok = false;
            break;
        }
        DWORD written = 0;
        if (!WriteFile(out, chunk.data(), want, &written, nullptr) ||
            written != want) {
            ok = false;
            break;
        }
        done += written;
    }
    CloseHandle(out);
    if (!ok) DeleteFileW(dest.c_str());
    return ok;
}

}  // namespace

int APIENTRY wWinMain(HINSTANCE, HINSTANCE, LPWSTR, int) {
    wchar_t selfPath[MAX_PATH * 4];
    if (!GetModuleFileNameW(nullptr, selfPath, (DWORD)std::size(selfPath)))
        return Fail(L"Cannot resolve the setup executable path.");
    std::wstring self(selfPath);

    ElevationArgs elevation;
    if (!ParseElevationArgs(&elevation))
        return Fail(L"Invalid elevated setup resume arguments.");
    // 2026-12-14：提权直启（Windows「设置→安装的应用」对 HKLM 卸载项会
    // 以提权态直接拉起 uninstall.exe，不带 --elevated-resume）。旧逻辑落进
    // 非 resume 分支：建普通 temp session、启动向导时不传受保护会话，而
    // 向导继承提权令牌 → validateProtectedSession 见「提权但无受保护会话」
    // 抛 missing protected session（正常卸载路径被误拒）。
    // 修：提权直启也走受保护会话模式，仍由 bootstrapper 建 session 并传
    // --elevated --protected-session，向导的 INS-60 校验因此成立。
    const bool directElevated = !elevation.resume && IsProcessElevated();
    const bool protectedMode = elevation.resume || directElevated;
    std::uint8_t expectedSha[32];
    std::uint8_t expectedResumeSha[32];
    HANDLE file = INVALID_HANDLE_VALUE;
    if (elevation.resume) {
        if (elevation.externalSession)
            return Fail(L"Elevated setup does not accept external session paths.");
        if (!IsProcessElevated())
            return Fail(L"Elevated setup resume requires an elevated process.");
        if (!ParseSha256(elevation.expectedSha, expectedSha))
            return Fail(L"Missing or invalid trusted payload SHA256.");
        // resume_options.json 的内容摘要与载荷同模式钉定（2026-11-25
        // 计划后续加固项，2026-12-09 实施）：提权前向导写状态时算好
        // 摘要、经提权命令行传入；缺失/格式不对即失败关闭，内容比对
        // 在状态文件拷入受保护 session 后进行（见下方拷贝块）。
        if (!ParseSha256(elevation.resumeOptionsSha, expectedResumeSha))
            return Fail(L"Missing or invalid resume options SHA256.");
        // Open before verification and deny write/delete sharing until footer,
        // payload and ZIP-W have all been consumed. Path-based CMSG inspection
        // is then pinned to this same non-replaceable filesystem object.
        file = CreateFileW(self.c_str(), GENERIC_READ, FILE_SHARE_READ,
                           nullptr, OPEN_EXISTING, 0, nullptr);
        if (file == INVALID_HANDLE_VALUE)
            return Fail(L"Cannot open the setup executable.");
        if (!VerifyTrustedPublisher(self, file)) {
            CloseHandle(file);
            return Fail(L"Setup Authenticode or publisher verification failed.");
        }
    }

    // Fast single-instance pre-check: the wizard holds this mutex
    // for its whole lifetime (see the wizard runner). Advisory
    // only -- two shells can both pass before either wizard starts,
    // so the wizard re-checks authoritatively. Skips the expensive
    // payload hash + extraction when an instance is already up. Elevated
    // resume skips this pre-check: the wizard's authoritative --resume-options
    // path waits for the unelevated owner to exit and release the mutex.
    if (!elevation.resume) {
        HANDLE existing =
            OpenMutexW(SYNCHRONIZE, FALSE, L"AuraDSP-Setup-Instance");
        if (existing) {
            CloseHandle(existing);
            const bool silent = HasSilentFlag(GetCommandLineW());
            if (!silent) {
                MessageBoxW(
                    nullptr,
                    L"AuraDSP 安装程序已在运行，请切换到已打开的安装窗口继续。\n\n"
                    L"Another AuraDSP Setup is already running. "
                    L"Switch to the open Setup window to continue.",
                    L"AuraDSP Setup", MB_OK | MB_ICONINFORMATION);
            }
            return 1;
        }
    }

    if (file == INVALID_HANDLE_VALUE) {
        file = CreateFileW(self.c_str(), GENERIC_READ, FILE_SHARE_READ,
                           nullptr, OPEN_EXISTING, 0, nullptr);
        if (file == INVALID_HANDLE_VALUE)
            return Fail(L"Cannot open the setup executable.");
    }
    // 提权直启（非 resume）同样在提权态运行自身：与 resume 分支同口径
    // 校验发布者 pin（test 签名下宏关闭时恒真），避免任何提权运行来源
    // 未经 Authenticode 校验。
    if (directElevated && !VerifyTrustedPublisher(self, file)) {
        CloseHandle(file);
        return Fail(L"Setup Authenticode or publisher verification failed.");
    }
    LARGE_INTEGER sizeLi;
    if (!GetFileSizeEx(file, &sizeLi) || sizeLi.QuadPart < (LONGLONG)kFooterSize) {
        CloseHandle(file);
        return Fail(L"This setup file is incomplete (missing footer).");
    }
    std::uint64_t fileSize = (std::uint64_t)sizeLi.QuadPart;

    std::uint64_t footerOffset = 0;
    std::uint8_t footer[kFooterSize];
    if (!FindFooterOffset(file, fileSize, &footerOffset) ||
        !ReadExact(file, footerOffset, footer, (DWORD)kFooterSize)) {
        CloseHandle(file);
        return Fail(L"Cannot read the setup footer.");
    }
    if (memcmp(footer, kFooterMagic, 8) != 0 || Rd32(footer + 8) != 1) {
        CloseHandle(file);
        return Fail(L"This setup file is not a valid AuraDSP package.");
    }
    std::uint64_t offW = Rd64(footer + 16), lenW = Rd64(footer + 24);
    std::uint64_t offP = Rd64(footer + 32), lenP = Rd64(footer + 40);
    const std::uint8_t* wantSha = footer + 48;
    if (offW == 0 || offW + lenW != offP ||
        offP + lenP != footerOffset ||
        lenW > kMaxWizardBytes || lenP > kMaxPayloadBytes) {
        CloseHandle(file);
        return Fail(L"Setup package layout is corrupted.");
    }

    // 1) Verify product payload integrity before running anything.
    std::uint8_t gotSha[32];
    if (!Sha256Range(file, offP, lenP, gotSha) ||
        memcmp(gotSha, wantSha, 32) != 0 ||
        (elevation.resume && memcmp(gotSha, expectedSha, 32) != 0)) {
        CloseHandle(file);
        return Fail(L"Payload integrity check failed (SHA256 mismatch).\n"
                    L"Please re-download the installer.");
    }
    char shaTag[9];
    static const char* kPayloadHex = "0123456789abcdef";
    for (int i = 0; i < 4; ++i) {
        shaTag[2 * i] = kPayloadHex[gotSha[i] >> 4];
        shaTag[2 * i + 1] = kPayloadHex[gotSha[i] & 15];
    }
    shaTag[8] = 0;

    // 2) Extract the wizard runtime (ZIP-W, stored entries only).
    std::vector<std::uint8_t> zipW((size_t)lenW);
    if (!ReadExact(file, offW, zipW.data(), (DWORD)lenW)) {
        CloseHandle(file);
        return Fail(L"Cannot read the wizard segment.");
    }

    std::wstring session;
    if (protectedMode) {
        ProtectedSessionFailure failure;
        const wchar_t* detail = nullptr;
        DWORD error = ERROR_SUCCESS;
        if (!CreateProtectedSession(std::wstring(shaTag, shaTag + 8), &session,
                                    &failure, &detail, &error)) {
            CloseHandle(file);
            wchar_t message[512];
            swprintf_s(message, L"Cannot create the protected elevated session.\n\n"
                       L"Stage: %s (%s)\nSystem error: %lu (0x%08lX)",
                       ProtectedSessionFailureName(failure), detail,
                       static_cast<unsigned long>(error),
                       static_cast<unsigned long>(error));
            return Fail(message);
        }
    } else {
        CloseHandle(file);
        file = INVALID_HANDLE_VALUE;
        wchar_t tempRoot[MAX_PATH];
        if (!GetTempPathW((DWORD)std::size(tempRoot), tempRoot))
            return Fail(L"Cannot resolve the temp directory.");
        std::uint8_t random[16];
        if (BCryptGenRandom(nullptr, random, sizeof(random),
                            BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0)
            return Fail(L"Cannot create a unique temp session.");
        static const wchar_t* kHex = L"0123456789abcdef";
        std::wstring nonce(32, L'0');
        for (size_t i = 0; i < sizeof(random); ++i) {
            nonce[2 * i] = kHex[random[i] >> 4];
            nonce[2 * i + 1] = kHex[random[i] & 15];
        }
        session = std::wstring(tempRoot) + L"AuraDSP-Setup-" + nonce;
        if (!CreateDirectoryW(session.c_str(), nullptr))
            return Fail(L"Cannot create the temp extraction directory.");
    }
    std::wstring setupImage = self;
    if (protectedMode) {
        setupImage = session + L"\\setup-image.exe";
        if (!CopySetupImage(file, fileSize, setupImage)) {
            CloseHandle(file);
            CleanupSession(session, protectedMode);
            return Fail(L"Cannot protect the complete setup image.");
        }
        CloseHandle(file);
        file = INVALID_HANDLE_VALUE;
    }
    std::wstring wizardDir = session + L"\\wizard";
    if (!EnsureDir(wizardDir)) {
        CleanupSession(session, protectedMode);
        return Fail(L"Cannot create the wizard extraction directory.");
    }
    if (!ExtractStoredZip(zipW.data(), zipW.size(), wizardDir)) {
        CleanupSession(session, protectedMode);
        return Fail(L"Failed to extract the wizard runtime.");
    }
    std::wstring wizardExe = wizardDir + L"\\auradsp_setup.exe";
    if (GetFileAttributesW(wizardExe.c_str()) == INVALID_FILE_ATTRIBUTES) {
        CleanupSession(session, protectedMode);
        return Fail(L"Wizard executable is missing from the package.");
    }

    // 3) Launch the wizard. Elevated resume uses only allowlisted UI state;
    // all executable, payload and session locations are rebuilt locally.
    std::wstring tail = elevation.resume ? elevation.forwarded
                                         : CommandLineTail(GetCommandLineW());
    std::wstring cmd = L"\"" + wizardExe + L"\"";
    // ParseElevationArgs runs for both normal and resume launches, so the
    // same exact-token uninstall decision covers --uninstall,
    // --mode uninstall and --auto-uninstall under either command channel.
    bool uninstall = IEquals(BaseName(self), L"uninstall.exe") ||
                     elevation.uninstallRequested;
    // L-15 (2026-12-20): whenever the local decision is "uninstall" the wizard
    // must reach the same decision. The old guard only added the flag when no
    // --mode token was present, so two conflict combinations split: uninstall.exe
    // launched with "--mode install" (wizard would install), and "--mode
    // --uninstall" (the wizard's parser consumes the token after --mode as its
    // value, swallowing --uninstall). The wizard's uninstall decision is
    // monotonic - no later token switches it back - so adding the exact pair is
    // idempotent; skip only when that pair is already on the command line.
    // RV22-INS-01: 补的对插在 tail 之前——tail 尾部悬空值选项
    // （--setup-exe 无值）会把跟在后面的 --mode 当值吞掉；卸载单调，
    // 前置后 tail 里的 --mode install 也翻不回去。
    if (uninstall && !HasModeUninstall(tail))
        cmd += L" --mode uninstall";
    if (!tail.empty()) cmd += L" " + tail;
    if (protectedMode && uninstall) {
        size_t slash = self.find_last_of(L"\\/");
        std::wstring oldManifest =
            self.substr(0, slash == std::wstring::npos ? 0 : slash + 1) +
            L"install_manifest.json";
        std::wstring newManifest = session + L"\\install_manifest.json";
        if (!CopyFileW(oldManifest.c_str(), newManifest.c_str(), FALSE)) {
            CleanupSession(session, protectedMode);
            return Fail(L"Cannot protect the elevated uninstall manifest.");
        }
        // INS-45: tell the wizard the original uninstall.exe
        // directory (locally constructed, never forwarded from the
        // caller) so it can verify manifest.installDir against it;
        // the manifest copy lives in the protected session, whose
        // path must not become the uninstall root.
        std::wstring uninstallDir =
            self.substr(0, slash == std::wstring::npos ? 0 : slash);
        cmd += L" --uninstall-dir \"" + uninstallDir + L"\"";
    }
    if (elevation.resume) {
        std::wstring oldState = elevation.resumeSession + L"\\resume_options.json";
        std::wstring newState = session + L"\\resume_options.json";
        // INS-1: missing resume state must fail closed. The old code
        // silently launched the elevated wizard without --resume-options,
        // which then installed with default options (default dir,
        // asio/vaio=true) via auto-start -- the opposite of fail-closed.
        if (GetFileAttributesW(oldState.c_str()) == INVALID_FILE_ATTRIBUTES) {
            CleanupSession(session, protectedMode);
            return Fail(L"Elevated resume state is missing.");
        }
        if (!CopyFileW(oldState.c_str(), newState.c_str(), FALSE)) {
            CleanupSession(session, protectedMode);
            return Fail(L"Cannot protect the elevated resume state.");
        }
        // 内容认证（与载荷摘要同模式）：oldState 位于未提权会话目录，
        // 写出与提权拷贝之间可被同用户进程篡改；对受保护副本复算
        // SHA256 并与提权命令行钉定的摘要比对，不符即失败关闭——
        // 未认证的选项内容不得交给提权向导消费。
        {
            HANDLE stateFile = CreateFileW(newState.c_str(), GENERIC_READ,
                                           FILE_SHARE_READ, nullptr,
                                           OPEN_EXISTING, 0, nullptr);
            if (stateFile == INVALID_HANDLE_VALUE) {
                CleanupSession(session, protectedMode);
                return Fail(L"Cannot open the protected resume state.");
            }
            LARGE_INTEGER stateSize{};
            std::uint8_t stateSha[32];
            bool stateOk =
                GetFileSizeEx(stateFile, &stateSize) &&
                stateSize.QuadPart >= 0 &&
                Sha256Range(stateFile, 0,
                            static_cast<std::uint64_t>(stateSize.QuadPart),
                            stateSha) &&
                memcmp(stateSha, expectedResumeSha, 32) == 0;
            CloseHandle(stateFile);
            if (!stateOk) {
                CleanupSession(session, protectedMode);
                return Fail(L"Elevated resume state integrity check failed "
                            L"(SHA256 mismatch).");
            }
        }
        cmd += L" --resume-options \"" + newState + L"\"";
    }
    if (protectedMode) {
        // 受保护会话模式（elevated resume 或提权直启）都以此告知向导：
        // 提权态 + 会话即 bootstrapper 建的受保护 session。
        cmd += L" --elevated --protected-session \"" + session + L"\"";
    }
    cmd += L" --setup-exe \"" + setupImage + L"\" --payload-off ";
    cmd += std::to_wstring(offP);
    cmd += L" --payload-len ";
    cmd += std::to_wstring(lenP);
    cmd += L" --payload-sha256 \"" + Sha256Hex(gotSha) + L"\"";
    cmd += L" --session-dir \"" + session + L"\"";

    std::vector<wchar_t> cmdBuf(cmd.begin(), cmd.end());
    cmdBuf.push_back(L'\0');
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (!CreateProcessW(wizardExe.c_str(), cmdBuf.data(), nullptr, nullptr,
                        FALSE, 0, nullptr, wizardDir.c_str(), &si, &pi)) {
        CleanupSession(session, protectedMode);
        return Fail(L"Failed to launch the setup wizard.");
    }
    CloseHandle(pi.hThread);
    const bool silent = HasSilentFlag(GetCommandLineW());
    int wizardExitCode = 0;
    bool haveWizardExitCode = false;
    if (protectedMode) {
        // 受保护会话由 bootstrapper 创建，收尾也由 bootstrapper 负责
        // （elevated resume 与提权直启同口径）。
        WaitForSingleObject(pi.hProcess, INFINITE);
        DWORD code = 0;
        if (GetExitCodeProcess(pi.hProcess, &code)) {
            wizardExitCode = static_cast<int>(code);
            haveWizardExitCode = true;
        }
        // Give the protected-session cleanup script time to remove locked files
        // and its own session before the bootstrapper applies the final sweep.
        for (int attempt = 0; attempt < 100 &&
             GetFileAttributesW(session.c_str()) != INVALID_FILE_ATTRIBUTES;
             ++attempt) {
            Sleep(100);
        }
        CleanupSession(session, protectedMode);
    } else if (silent) {
        // INS-51：非受保护静默安装/卸载等待向导结束并透传退出码。
        WaitForSingleObject(pi.hProcess, INFINITE);
        DWORD code = 0;
        if (GetExitCodeProcess(pi.hProcess, &code)) {
            wizardExitCode = static_cast<int>(code);
            haveWizardExitCode = true;
        }
    }
    CloseHandle(pi.hProcess);
    if (elevation.resume || silent) {
        return haveWizardExitCode ? wizardExitCode : 1;
    }
    return 0;
}
