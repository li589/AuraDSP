#!/usr/bin/env python3
"""Windows Setup 提权完整性回归测试（无 UAC、无真实安装）。

C++ harness 直接包含并执行生产 bootstrapper.cpp，只拦截进程启动、路径
解析和消息框；签名检查由显式测试宏跳过，绝不修改证书或系统信任存储。
Dart 侧用 flutter test 执行生产参数解析与载荷摘要校验。
"""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]
INSTALLER = ROOT / "installer"
BOOTSTRAPPER_DIR = INSTALLER / "windows" / "custom_installer" / "bootstrapper"
WIZARD = INSTALLER / "windows" / "custom_installer" / "wizard"
sys.path.insert(0, str(INSTALLER))

from packkit.paths import ENV_SANITIZER  # noqa: E402
from packkit.windows import setup_image  # noqa: E402

FAILURES: list[str] = []

# resume 状态夹具正文与其 SHA256（提权前向导按载荷同模式钉定的摘要；
# run_case 缺省传此值，篡改/缺失用例显式覆盖）。
RESUME_OPTIONS_TEXT = '{"installDir":"C:\\\\AuraDSP"}'
RESUME_OPTIONS_SHA = hashlib.sha256(
    RESUME_OPTIONS_TEXT.encode("utf-8")).hexdigest()


def check(name: str, cond: bool, extra: str = "") -> None:
    print(f"  {'PASS' if cond else 'FAIL'} {name} {extra}")
    if not cond:
        FAILURES.append(name)


def stored_zip(entries: dict[str, bytes]) -> bytes:
    import io

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_STORED) as zf:
        for name, data in entries.items():
            zf.writestr(name, data)
    return buf.getvalue()


HARNESS = r'''
#include <windows.h>
#include <shellapi.h>
#include <bcrypt.h>
#include <wincrypt.h>
#include <wintrust.h>
#include <softpub.h>
#include <shlobj.h>
#include <sddl.h>
#include <aclapi.h>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <map>
#include <string>

static auto RealCreateFileW = &::CreateFileW;
static auto RealCreateDirectoryW = &::CreateDirectoryW;

#define AURADSP_SETUP_TEST_HARNESS
#define wWinMain BootstrapperEntry
#define GetModuleFileNameW TestGetModuleFileNameW
#define GetCommandLineW TestGetCommandLineW
#define GetTempPathW TestGetTempPathW
#define BCryptGenRandom TestBCryptGenRandom
#define CreateDirectoryW TestCreateDirectoryW
#define CreateDirectoryExW TestCreateDirectoryExW
#define CreateFileW TestCreateFileW
#define SHGetFolderPathW TestSHGetFolderPathW
#define CreateProcessW TestCreateProcessW
#define MessageBoxW TestMessageBoxW
#define OpenMutexW TestOpenMutexW
#define SetNamedSecurityInfoW TestSetNamedSecurityInfoW
#define GetSecurityInfo TestGetSecurityInfo
#define GetFileInformationByHandleEx TestGetFileInformationByHandleEx
#define GetFinalPathNameByHandleW TestGetFinalPathNameByHandleW
#define WaitForSingleObject TestWaitForSingleObject
#define GetExitCodeProcess TestGetExitCodeProcess
#define Sleep TestSleep
#ifdef AURADSP_SETUP_TEST_VERIFY_MOCKS
#define WinVerifyTrust TestWinVerifyTrust
#define CryptQueryObject TestCryptQueryObject
#define CryptMsgGetParam TestCryptMsgGetParam
#define CertFindCertificateInStore TestCertFindCertificateInStore
#define CryptHashCertificate TestCryptHashCertificate
#define CertFreeCertificateContext TestCertFreeCertificateContext
#define CryptMsgClose TestCryptMsgClose
#define CertCloseStore TestCertCloseStore
#endif

static std::wstring g_setup;
static std::wstring g_replacement;
static std::wstring g_temp;
static std::wstring g_program_data;
static std::wstring g_capture;
static std::wstring g_command_line;
static std::wstring g_launched_app;
static std::wstring g_launched_cmd;
static std::wstring g_message;
static std::wstring g_root_mode = L"new";
static bool g_launched = false;
static bool g_waited = false;
static int g_wizard_exit_code = 0;
static bool g_existing_mutex = false;
static bool g_replace_after_verify = false;
static bool g_replace_attempted = false;
static bool g_replace_succeeded = false;
static bool g_verify_had_handle = false;
static bool g_verify_share_read_only = false;
static int g_owner_updates = 0;
static int g_security_queries = 0;
static int g_reparse_queries = 0;
static int g_final_path_queries = 0;
static bool g_creation_sd_valid = true;
static int g_creation_sd_checks = 0;
static std::map<HANDLE, std::wstring> g_handle_paths;
static std::map<HANDLE, DWORD> g_handle_shares;

static std::wstring ProtectedBase() {
    return g_program_data + L"\\AuraDSP-Setup-";
}
static bool IsProtectedPath(const std::wstring& path) {
    std::wstring base = ProtectedBase();
    return path.size() >= base.size() + 32 &&
           _wcsnicmp(path.c_str(), base.c_str(), base.size()) == 0;
}
static std::wstring SessionRoot(const std::wstring& path) {
    return path.substr(0, ProtectedBase().size() + 32);
}
static bool IsProtectedCreationPath(const std::wstring& path) {
    if (!IsProtectedPath(path)) return false;
    std::wstring root = SessionRoot(path);
    if (_wcsicmp(path.c_str(), root.c_str()) == 0) return true;
    if (path.size() <= root.size() || path[root.size()] != L'\\') return false;
    std::wstring remainder = path.substr(root.size());
    return remainder.find(L'\\', 1) == std::wstring::npos;
}
static DWORD CopyPath(const std::wstring& src, LPWSTR dst, DWORD cap) {
    if (src.size() + 1 > cap) return 0;
    wcscpy_s(dst, cap, src.c_str());
    return static_cast<DWORD>(src.size());
}
static HANDLE TestCreateFileW(LPCWSTR path, DWORD access, DWORD share,
    LPSECURITY_ATTRIBUTES sa, DWORD disposition, DWORD flags, HANDLE tmpl) {
    HANDLE h = RealCreateFileW(path, access, share, sa, disposition, flags, tmpl);
    if (h != INVALID_HANDLE_VALUE) {
        g_handle_paths[h] = path;
        g_handle_shares[h] = share;
    }
    return h;
}
static DWORD TestGetModuleFileNameW(HMODULE, LPWSTR p, DWORD n) {
    return CopyPath(g_setup, p, n);
}
static LPWSTR TestGetCommandLineW() { return g_command_line.data(); }
static DWORD TestGetTempPathW(DWORD n, LPWSTR p) {
    return CopyPath(g_temp, p, n);
}
static NTSTATUS WINAPI TestBCryptGenRandom(BCRYPT_ALG_HANDLE, PUCHAR buffer,
    ULONG length, ULONG) {
    for (ULONG i = 0; i < length; ++i) buffer[i] = static_cast<UCHAR>(i + 1);
    return 0;
}
static BOOL TestCreateDirectoryW(LPCWSTR path, LPSECURITY_ATTRIBUTES attributes) {
    return RealCreateDirectoryW(path, attributes);
}
static BOOL TestCreateDirectoryExW(LPCWSTR, LPCWSTR path,
                                  LPSECURITY_ATTRIBUTES attributes) {
    // INS-48：创建时必须带受保护 DACL（D:P SY/BA），但测试环境不真正
    // 应用 ACL（否则临时目录清理会被拒绝）；只校验 SD 形状后建普通目录。
    if (!attributes || !attributes->lpSecurityDescriptor) {
        g_creation_sd_valid = false;
    } else {
        LPWSTR sddl = nullptr;
        if (!ConvertSecurityDescriptorToStringSecurityDescriptorW(
                attributes->lpSecurityDescriptor, SDDL_REVISION_1,
                DACL_SECURITY_INFORMATION, &sddl, nullptr) || !sddl) {
            g_creation_sd_valid = false;
        } else {
            if (wcsstr(sddl, L"D:P") == nullptr ||
                wcsstr(sddl, L";;;SY)") == nullptr ||
                wcsstr(sddl, L";;;BA)") == nullptr) {
                g_creation_sd_valid = false;
            } else {
                ++g_creation_sd_checks;
            }
            LocalFree(sddl);
        }
    }
    return RealCreateDirectoryW(path, nullptr);
}
static HRESULT WINAPI TestSHGetFolderPathW(HWND, int, HANDLE, DWORD,
                                           LPWSTR path) {
    if (!path || g_program_data.empty()) return E_FAIL;
    if (g_program_data.size() + 1 > MAX_PATH) return E_FAIL;
    wcscpy_s(path, MAX_PATH, g_program_data.c_str());
    return S_OK;
}
static DWORD WINAPI TestWaitForSingleObject(HANDLE, DWORD) {
    g_waited = true;
    return WAIT_OBJECT_0;
}
static BOOL WINAPI TestGetExitCodeProcess(HANDLE, LPDWORD code) {
    if (!code) return FALSE;
    *code = static_cast<DWORD>(g_wizard_exit_code);
    return TRUE;
}
static DWORD WINAPI TestSleep(DWORD) { return 0; }
static BOOL TestCreateProcessW(LPCWSTR app, LPWSTR cmd, LPSECURITY_ATTRIBUTES,
    LPSECURITY_ATTRIBUTES, BOOL, DWORD, LPVOID, LPCWSTR, LPSTARTUPINFOW,
    LPPROCESS_INFORMATION pi) {
    g_launched = true;
    g_launched_app = app ? app : L"";
    g_launched_cmd = cmd ? cmd : L"";
    std::wstring imagePath = g_launched_cmd;
    const std::wstring marker = L"--setup-exe \"";
    const auto imageStart = imagePath.find(marker);
    if (imageStart != std::wstring::npos) {
        const auto pathStart = imageStart + marker.size();
        const auto pathEnd = imagePath.find(L'\"', pathStart);
        if (pathEnd != std::wstring::npos && !g_capture.empty()) {
            std::ifstream in(std::wstring(imagePath.begin() + pathStart,
                                           imagePath.begin() + pathEnd),
                             std::ios::binary);
            std::ofstream out(g_capture, std::ios::binary);
            out << in.rdbuf();
        }
    }
    pi->hProcess = reinterpret_cast<HANDLE>(2);
    pi->hThread = nullptr;
    return TRUE;
}
static int TestMessageBoxW(HWND, LPCWSTR text, LPCWSTR, UINT) {
    g_message = text ? text : L"";
    return IDOK;
}
static HANDLE TestOpenMutexW(DWORD, BOOL, LPCWSTR) {
    return g_existing_mutex ? reinterpret_cast<HANDLE>(1) : nullptr;
}
static DWORD TestSetNamedSecurityInfoW(LPWSTR, SE_OBJECT_TYPE,
    SECURITY_INFORMATION info, PSID owner, PSID, PACL dacl, PACL) {
    if (info & OWNER_SECURITY_INFORMATION) ++g_owner_updates;
    if (!(info & OWNER_SECURITY_INFORMATION) ||
        !(info & DACL_SECURITY_INFORMATION) ||
        !(info & PROTECTED_DACL_SECURITY_INFORMATION) ||
        !owner || !dacl) {
        g_creation_sd_valid = false;
    }
    return ERROR_SUCCESS;
}
static DWORD TestGetSecurityInfo(HANDLE h, SE_OBJECT_TYPE,
    SECURITY_INFORMATION, PSID*, PSID*, PACL*, PACL*,
    PSECURITY_DESCRIPTOR* out) {
    if (!out) return ERROR_INVALID_PARAMETER;
    auto it = g_handle_paths.find(h);
    if (it == g_handle_paths.end() || !IsProtectedPath(it->second))
        return ERROR_ACCESS_DENIED;
    ++g_security_queries;
    const wchar_t* sddl =
        L"O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)";
    if (_wcsicmp(it->second.c_str(), SessionRoot(it->second).c_str()) == 0 &&
        g_root_mode == L"existing-bad-owner") {
        sddl = L"O:S-1-5-21-1-2-3-1000D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)";
    } else if (_wcsicmp(it->second.c_str(), SessionRoot(it->second).c_str()) == 0 &&
               g_root_mode == L"existing-extra-ace") {
        sddl = L"O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;BU)";
    }
    return ConvertStringSecurityDescriptorToSecurityDescriptorW(
        sddl, SDDL_REVISION_1, out, nullptr) ? ERROR_SUCCESS : ERROR_GEN_FAILURE;
}
static BOOL TestGetFileInformationByHandleEx(HANDLE h,
    FILE_INFO_BY_HANDLE_CLASS infoClass, LPVOID out, DWORD size) {
    auto it = g_handle_paths.find(h);
    if (infoClass == FileAttributeTagInfo && out && size >= 8 &&
        it != g_handle_paths.end() && IsProtectedPath(it->second)) {
        ++g_reparse_queries;
        auto* tag = static_cast<FILE_ATTRIBUTE_TAG_INFO*>(out);
        tag->FileAttributes = FILE_ATTRIBUTE_DIRECTORY;
        tag->ReparseTag = 0;
        if ((g_root_mode == L"reparse-root" &&
             _wcsicmp(it->second.c_str(), SessionRoot(it->second).c_str()) == 0) ||
            (g_root_mode == L"reparse-session" &&
             _wcsicmp(it->second.c_str(), SessionRoot(it->second).c_str()) != 0)) {
            tag->FileAttributes |= FILE_ATTRIBUTE_REPARSE_POINT;
            tag->ReparseTag = IO_REPARSE_TAG_SYMLINK;
        }
        return TRUE;
    }
    SetLastError(ERROR_INVALID_PARAMETER);
    return FALSE;
}
static DWORD TestGetFinalPathNameByHandleW(HANDLE h, LPWSTR out, DWORD cap,
    DWORD) {
    auto it = g_handle_paths.find(h);
    if (it == g_handle_paths.end() || !IsProtectedPath(it->second)) return 0;
    ++g_final_path_queries;
    return CopyPath(L"\\\\?\\" + it->second, out, cap);
}
#ifdef AURADSP_SETUP_TEST_VERIFY_MOCKS
static LONG TestWinVerifyTrust(HWND, GUID*, LPVOID data) {
    auto* trust = static_cast<WINTRUST_DATA*>(data);
    if (trust->dwStateAction == WTD_STATEACTION_CLOSE) return ERROR_SUCCESS;
    HANDLE h = trust->pFile ? trust->pFile->hFile : nullptr;
    g_verify_had_handle = h && h != INVALID_HANDLE_VALUE;
    auto share = g_handle_shares.find(h);
    g_verify_share_read_only = g_verify_had_handle &&
        share != g_handle_shares.end() && share->second == FILE_SHARE_READ;
    // INS-72: verify-fail mode exercises the publisher gate's
    // failure path (previously the mock always succeeded).
    if (g_root_mode == L"verify-fail") return 0x800B0100L;
    if (g_replace_after_verify && !g_replace_attempted) {
        g_replace_attempted = true;
        g_replace_succeeded = MoveFileExW(g_replacement.c_str(), g_setup.c_str(),
            MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != 0;
    }
    return ERROR_SUCCESS;
}
static BOOL TestCryptQueryObject(DWORD objectType, const void* objectData,
    DWORD contentFlags, DWORD formatFlags, DWORD flags, DWORD* encoding,
    DWORD* contentType, DWORD* formatType, HCERTSTORE* store, HCRYPTMSG* msg,
    const void* context) {
    (void)objectType;
    (void)objectData;
    (void)formatFlags;
    (void)flags;
    (void)encoding;
    (void)contentType;
    (void)formatType;
    (void)context;
    if (!(contentFlags & CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED))
        return FALSE;
    if (store) *store = reinterpret_cast<HCERTSTORE>(1);
    if (msg) *msg = reinterpret_cast<HCRYPTMSG>(1);
    return TRUE;
}
static BOOL TestCryptMsgGetParam(HCRYPTMSG, DWORD param, DWORD,
    void* out, DWORD* size) {
    if (param == CMSG_SIGNER_COUNT_PARAM) {
        if (!size || *size < sizeof(DWORD)) return FALSE;
        *static_cast<DWORD*>(out) = 1;
        return TRUE;
    }
    if (param == CMSG_SIGNER_CERT_ID_PARAM) {
        if (!out) { *size = 4; return TRUE; }
        if (*size < 4) return FALSE;
        memset(out, 0x42, 4);
        *size = 4;
        return TRUE;
    }
    return FALSE;
}
static PCCERT_CONTEXT TestCertFindCertificateInStore(HCERTSTORE, DWORD, DWORD,
    DWORD, const void*, PCCERT_CONTEXT) {
    static BYTE encoded[1] = {0x30};
    static CERT_CONTEXT cert{};
    cert.pbCertEncoded = encoded;
    cert.cbCertEncoded = 1;
    return &cert;
}
static BOOL TestCryptHashCertificate(HCRYPTPROV_LEGACY, ALG_ID, DWORD,
    const BYTE*, DWORD, BYTE* out, DWORD* size) {
    static const BYTE thumb[20] = {
        0x00,0x11,0x22,0x33,0x44,0x55,0x66,0x77,0x88,0x99,
        0xaa,0xbb,0xcc,0xdd,0xee,0xff,0x00,0x11,0x22,0x33};
    if (*size < sizeof(thumb)) return FALSE;
    memcpy(out, thumb, sizeof(thumb));
    // INS-72: bad-publisher mode returns a thumbprint that does
    // not match the pinned trusted publisher.
    if (g_root_mode == L"bad-publisher") out[0] ^= 0xFF;
    *size = sizeof(thumb);
    return TRUE;
}
static BOOL TestCertFreeCertificateContext(PCCERT_CONTEXT) { return TRUE; }
static BOOL TestCryptMsgClose(HCRYPTMSG) { return TRUE; }
static BOOL TestCertCloseStore(HCERTSTORE, DWORD) { return TRUE; }
#endif

#include "bootstrapper.cpp"

static std::string Utf8(const std::wstring& value) {
    if (value.empty()) return "";
    int n = WideCharToMultiByte(CP_UTF8, 0, value.data(),
        static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
    std::string out(n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, value.data(),
        static_cast<int>(value.size()), out.data(), n, nullptr, nullptr);
    return out;
}

int wmain(int argc, wchar_t** argv) {
    if (argc < 5) return 90;
    g_setup = argv[1];
    g_temp = argv[2];
    g_program_data = argv[3];
    std::wstring expected = argv[4];
    if (g_temp.empty() || g_temp.back() != L'\\') g_temp += L'\\';
    if (argc >= 11 && wcscmp(argv[10], L"-") != 0) g_capture = argv[10];
    // argv[11]：提权直启模式（2026-12-14）。"direct" 时不构造
    // --elevated-resume 命令行——模拟 Windows「设置→应用→卸载」对 HKLM
    // 卸载项以提权态直接拉起 uninstall.exe 的真实入口。harness 的
    // IsProcessElevated() 恒真，因此这正是「已提权但无 resume」的场景。
    const bool direct = argc >= 12 && wcscmp(argv[11], L"direct") == 0;
    if (direct) {
        g_command_line = L"\"fixture.exe\"";
        if (argc >= 13 && wcscmp(argv[12], L"uninstall") == 0)
            g_command_line += L" --uninstall";
    } else {
        g_command_line = L"\"fixture.exe\" --elevated-resume \"" +
            g_temp.substr(0, g_temp.size() - 1) + L"\\..\\legacy-session\" "
            L"--payload-sha256 \"" + expected +
            L"\" --auto-start";
    }
    if (!direct && argc >= 6 && wcscmp(argv[5], L"-") != 0) {
        g_command_line += L" --protected-session \"" + std::wstring(argv[5]) + L"\"";
    }
    g_existing_mutex = argc >= 7 && wcscmp(argv[6], L"1") == 0;
    if (argc >= 8) g_root_mode = argv[7];
    if (argc >= 9) {
        g_replace_after_verify = true;
        g_replacement = argv[8];
    }
    // argv[9]：resume 状态摘要钉定（2026-12-09）。"-" 表示不带该参数
    // （缺失用例）；其余值原样进提权命令行（与提权前向导同模式）。
    if (argc >= 10 && wcscmp(argv[9], L"-") != 0) {
        g_command_line += L" --resume-options-sha256 \"" +
            std::wstring(argv[9]) + L"\"";
    }
    // argv[13]：原始附加参数矩阵。作为一个已经引用好的命令行片段追加，
    // CommandLineToArgvW 仍按生产 Windows 规则拆分。
    if (argc >= 14 && wcscmp(argv[13], L"-") != 0)
        g_command_line += L" " + std::wstring(argv[13]);
    // argv[14]：模拟向导退出码（INS-51 透传测试）。
    if (argc >= 15 && wcscmp(argv[14], L"-") != 0)
        g_wizard_exit_code = _wtoi(argv[14]);
    int rc = BootstrapperEntry(nullptr, nullptr, nullptr, 0);
    std::cout << "RC=" << rc << "\nLAUNCHED=" << (g_launched ? 1 : 0)
              << "\nWAITED=" << (g_waited ? 1 : 0)
              << "\nAPP=" << Utf8(g_launched_app)
              << "\nCMD=" << Utf8(g_launched_cmd)
              << "\nMESSAGE=" << Utf8(g_message)
              << "\nSECURITY_QUERIES=" << g_security_queries
              << "\nREPARSE_QUERIES=" << g_reparse_queries
              << "\nFINAL_PATH_QUERIES=" << g_final_path_queries
              << "\nOWNER_UPDATES=" << g_owner_updates
              << "\nCREATION_SD_VALID=" << (g_creation_sd_valid ? 1 : 0)
              << "\nCREATION_SD_CHECKS=" << g_creation_sd_checks
              << "\nVERIFY_HAD_HANDLE=" << (g_verify_had_handle ? 1 : 0)
              << "\nVERIFY_SHARE_READ_ONLY=" << (g_verify_share_read_only ? 1 : 0)
              << "\nREPLACE_ATTEMPTED=" << (g_replace_attempted ? 1 : 0)
              << "\nREPLACE_SUCCEEDED=" << (g_replace_succeeded ? 1 : 0)
              << std::endl;
    return rc;
}
'''


def build_harness(work: Path) -> tuple[Path, Path, Path]:
    src = work / "src"
    src.mkdir()
    (src / "harness.cpp").write_text(HARNESS, encoding="utf-8")
    (src / "trusted_publisher.h").write_text(
        "#pragma once\n#define AURADSP_TRUSTED_PUBLISHER_THUMBPRINT "
        'L"00112233445566778899AABBCCDDEEFF00112233"\n', encoding="utf-8")
    (src / "CMakeLists.txt").write_text(
        "cmake_minimum_required(VERSION 3.20)\n"
        "project(setup_elevation_integrity CXX)\n"
        "set(CMAKE_CXX_STANDARD 17)\n"
        "set(CMAKE_CXX_STANDARD_REQUIRED ON)\n"
        "add_executable(harness harness.cpp)\n"
        "add_executable(harness_signed_gate harness.cpp)\n"
        "add_executable(harness_verify_race harness.cpp)\n"
        "target_compile_definitions(harness PRIVATE AURADSP_SETUP_UNSIGNED_TEST_ONLY)\n"
        "target_compile_definitions(harness_verify_race PRIVATE AURADSP_SETUP_TEST_VERIFY_MOCKS)\n"
        f"target_include_directories(harness PRIVATE \"{src.as_posix()}\" \"{BOOTSTRAPPER_DIR.as_posix()}\")\n"
        f"target_include_directories(harness_signed_gate PRIVATE \"{src.as_posix()}\" \"{BOOTSTRAPPER_DIR.as_posix()}\")\n"
        f"target_include_directories(harness_verify_race PRIVATE \"{src.as_posix()}\" \"{BOOTSTRAPPER_DIR.as_posix()}\")\n"
        "target_link_libraries(harness PRIVATE bcrypt shell32 shlwapi wintrust crypt32 advapi32)\n"
        "target_link_libraries(harness_signed_gate PRIVATE bcrypt shell32 shlwapi wintrust crypt32 advapi32)\n"
        "target_link_libraries(harness_verify_race PRIVATE bcrypt shell32 shlwapi wintrust crypt32 advapi32)\n"
        "if(MSVC)\n"
        "  target_compile_options(harness PRIVATE /utf-8 /W4)\n"
        "  target_compile_options(harness_signed_gate PRIVATE /utf-8 /W4)\n"
        "  target_compile_options(harness_verify_race PRIVATE /utf-8 /W4)\n"
        "endif()\n",
        encoding="utf-8",
    )
    build = work / "build"
    configure = ["cmake", "-S", str(src), "-B", str(build)]
    if os.name == "nt":
        configure += ["-A", "x64"]
    for command in (configure, ["cmake", "--build", str(build), "--config", "Release"]):
        result = subprocess.run(command, capture_output=True, text=True,
                                encoding="utf-8", errors="replace")
        if result.returncode != 0:
            raise RuntimeError((result.stdout + result.stderr).strip())
    exe = build / "Release" / "harness.exe"
    signed_gate = build / "Release" / "harness_signed_gate.exe"
    verify_race = build / "Release" / "harness_verify_race.exe"
    if not exe.is_file():
        exe = build / "harness"
        signed_gate = build / "harness_signed_gate"
        verify_race = build / "harness_verify_race"
    if not exe.is_file() or not signed_gate.is_file() or not verify_race.is_file():
        raise RuntimeError("native harness build did not produce all executables")
    return exe, signed_gate, verify_race


def make_case(root: Path) -> tuple[Path, str, int, int]:
    payload = stored_zip({"payload/auradsp_app.exe": b"MZ-original-payload"})
    payload_sha = hashlib.sha256(payload).hexdigest()
    wizard = stored_zip({
        "auradsp_setup.exe": b"MZ-harmless-fixture-wizard",
        "wizard_manifest.json": ('{"payloadSha256":"%s"}' % payload_sha).encode(),
    })
    setup = root / "setup.exe"
    setup_image.assemble(setup, b"MZ-shell" + b"\0" * 64, wizard, payload)
    footer = setup.read_bytes()[-setup_image.FOOTER_SIZE:]
    _magic, _fmt, _flags, _off_w, _len_w, off_p, len_p, _sha = struct.unpack(
        setup_image.FOOTER_FMT, footer)
    (root / "legacy-session").mkdir()
    (root / "legacy-session" / "resume_options.json").write_text(
        RESUME_OPTIONS_TEXT, encoding="utf-8")
    (root / "program-data").mkdir()
    (root / "Temp").mkdir()
    return setup, payload_sha, off_p, len_p


def run_case(harness: Path, root: Path, expected: str,
             protected: Path | None = None,
             existing_mutex: bool = False,
             root_mode: str = "new",
             replacement: Path | None = None,
             setup_path: Path | None = None,
             resume_sha: str | None = None,
             capture: Path | None = None,
             direct: str | None = None,
             extra_args: str | None = None,
             wizard_exit_code: int | None = None) -> subprocess.CompletedProcess[str]:
    cmd = [str(harness), str(setup_path or root / "setup.exe"),
           str(root / "Temp") + os.sep, str(root / "program-data"), expected]
    if protected is not None:
        cmd.append(str(protected))
    elif existing_mutex:
        cmd.append("-")
    if existing_mutex:
        cmd.append("1")
    if root_mode != "new" or replacement is not None:
        while len(cmd) < 7:
            cmd.append("-")
        cmd.append(root_mode)
    if replacement is not None:
        cmd.append(str(replacement))
    # argv[9]：resume 状态摘要（2026-12-09 钉定）。缺省传夹具摘要；
    # "omit" 时 harness 不带 --resume-options-sha256（缺失用例）；
    # 其余字符串原样传入（篡改用例传被改内容的摘要）。
    while len(cmd) < 9:
        cmd.append("-")
    cmd.append("-" if resume_sha == "omit"
               else (resume_sha or RESUME_OPTIONS_SHA))
    if capture is not None:
        cmd.append(str(capture))
    # argv[11]：提权直启模式开关（2026-12-14）；argv[13] 为原始参数串。
    if direct == "uninstall" and extra_args is None:
        extra_args = "--uninstall"
    if direct is not None or extra_args is not None:
        while len(cmd) < 11:
            cmd.append("-")
        cmd.append("direct" if direct is not None else "-")
        # argv[12] 保留为空位以稳定后续参数下标。
        cmd.append("-")
        while len(cmd) < 13:
            cmd.append("-")
        cmd.append(extra_args if extra_args is not None else "-")
    if wizard_exit_code is not None:
        while len(cmd) < 14:
            cmd.append("-")
        cmd.append(str(wizard_exit_code))
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8",
                          errors="replace", timeout=30)


_WIZARD_VALUE_OPTIONS = {
    "--mode", "--setup-exe", "--payload-off", "--payload-len",
    "--payload-sha256", "--session-dir", "--protected-session",
    "--resume-options", "--uninstall-dir",
}


def _wizard_mode(stdout: str) -> str:
    """把 harness 输出的向导命令行按 SetupArgs.parse 语义判读 mode。

    RV22-INS-06：旧矩阵只数子串 `--mode uninstall` 出现次数——悬空
    值选项吞掉补对、值位置假对两形状子串计数都为 1 却分脑，假绿。
    这里镜像 wizard/lib/src/args.dart 的判读（值选项不吞 --* 与
    /silent、/S；卸载单调），真解析器本身由 wizard dart 测试钉住。
    """
    cmd = ""
    for line in stdout.splitlines():
        if line.startswith("CMD="):
            cmd = line[4:]
            break
    tokens = [t.strip('"') for t in re.findall(r'"[^"]*"|\S+', cmd)]
    mode = "install"
    i = 1  # tokens[0] 是向导 exe 路径
    while i < len(tokens):
        a = tokens[i]
        if a in _WIZARD_VALUE_OPTIONS:
            value = None
            if i + 1 < len(tokens):
                nxt = tokens[i + 1]
                if not nxt.startswith("--") and nxt not in ("/silent", "/S"):
                    value = nxt
            if value is not None:
                i += 1
                if a == "--mode" and value == "uninstall":
                    mode = "uninstall"
        elif a in ("--uninstall", "--auto-uninstall"):
            mode = "uninstall"
        i += 1
    return mode


def _run_uninstall_argument_matrix(harness: Path, work: Path) -> None:
    """finding-21：非 uninstall.exe 文件名也必须识别全部卸载入口。

    L-15（2026-12-20）：本地判定为卸载时，交给向导的命令行必须让向导
    解析出卸载（_wizard_mode 等价判读，非子串计数）——旧实现「命令行
    已有 --mode 就不补」留下两处分脑（uninstall.exe 配 --mode install；
    `--mode --uninstall` 被向导当作 --mode 的值吞掉），bootstrapper 走
    卸载保护清单而向导进安装流程。
    """
    print("== bootstrapper 卸载参数矩阵（direct / elevated-resume）==")
    cases = [
        ("--uninstall", "uninstall 开关"),
        ("--mode uninstall", "--mode uninstall"),
        ("--auto-uninstall", "--auto-uninstall"),
        ("--uninstall --mode install", "卸载信号 + 显式 install mode"),
        ("--mode --uninstall", "--mode 后紧跟 --uninstall（向导解析会吞掉它）"),
    ]
    for channel in ("direct", "resume"):
        for argument, label in cases:
            with tempfile.TemporaryDirectory(dir=work) as td:
                root = Path(td)
                _setup, sha, _off, _len = make_case(root)
                (root / "install_manifest.json").write_text(
                    '{"version":"1.0.0","installDir":"C:\\\\AuraDSP"}',
                    encoding="utf-8")
                r = run_case(
                    harness, root, sha,
                    direct="install" if channel == "direct" else None,
                    extra_args=argument)
                valid = (
                    r.returncode == 0 and "LAUNCHED=1" in r.stdout
                    and _wizard_mode(r.stdout) == "uninstall"
                    and "--uninstall-dir" in r.stdout
                    and f'--uninstall-dir "{root}"' in r.stdout
                    and "Cannot protect the elevated uninstall manifest"
                    not in r.stdout
                )
                check(f"{channel}: {label} -> 卸载/保护清单 + 向导侧同一结论",
                      valid, r.stdout.strip())

        # L-15 冲突组合：uninstall.exe 基名 + 显式 `--mode install`。
        # 旧实现因 modeArgumentPresent 不补 --mode uninstall，向导会进安装。
        with tempfile.TemporaryDirectory(dir=work) as td:
            root = Path(td)
            setup, sha, _off, _len = make_case(root)
            uninstall = root / "uninstall.exe"
            setup.rename(uninstall)
            (root / "install_manifest.json").write_text(
                '{"version":"1.0.0","installDir":"C:\\\\AuraDSP"}',
                encoding="utf-8")
            r = run_case(
                harness, root, sha, setup_path=uninstall,
                direct="install" if channel == "direct" else None,
                extra_args="--mode install")
            # resume 通道只转发允许清单，`--mode install` 本就不会到达向导。
            raw_mode_kept = ("--mode install" in r.stdout
                             if channel == "direct"
                             else "--mode install" not in r.stdout)
            valid = (r.returncode == 0 and "LAUNCHED=1" in r.stdout
                     and _wizard_mode(r.stdout) == "uninstall"
                     and raw_mode_kept
                     and f'--uninstall-dir "{root}"' in r.stdout
                     and "Cannot protect the elevated uninstall manifest"
                     not in r.stdout)
            check(f"{channel}: uninstall.exe --mode install -> 仍按卸载并强制 "
                  "--mode uninstall", valid, r.stdout.strip())

        # RV22-INS-01/06 两形状：尾部悬空值选项（补的 --mode 曾被当值
        # 吞掉）、值位置假对（--mode uninstall 处于 --setup-exe 值位，
        # 曾误判已有而不补）。子串计数对两形状都假绿，故判 _wizard_mode。
        for argument, label in (
                ("--silent --setup-exe", "尾部悬空值选项"),
                ("--setup-exe --mode uninstall", "值位置假对")):
            with tempfile.TemporaryDirectory(dir=work) as td:
                root = Path(td)
                setup, sha, _off, _len = make_case(root)
                uninstall = root / "uninstall.exe"
                setup.rename(uninstall)
                (root / "install_manifest.json").write_text(
                    '{"version":"1.0.0","installDir":"C:\\\\AuraDSP"}',
                    encoding="utf-8")
                r = run_case(
                    harness, root, sha, setup_path=uninstall,
                    direct="install" if channel == "direct" else None,
                    extra_args=argument)
                valid = (r.returncode == 0 and "LAUNCHED=1" in r.stdout
                         and _wizard_mode(r.stdout) == "uninstall"
                         and f'--uninstall-dir "{root}"' in r.stdout
                         and "Cannot protect the elevated uninstall manifest"
                         not in r.stdout)
                check(f"{channel}: uninstall.exe {label} -> 向导仍判卸载",
                      valid, r.stdout.strip())

        with tempfile.TemporaryDirectory(dir=work) as td:
            root = Path(td)
            _setup, sha, _off, _len = make_case(root)
            # 故意不提供 install_manifest.json：若误判为卸载，protected
            # manifest 复制会失败且 LAUNCHED=0。
            r = run_case(
                harness, root, sha,
                direct="install" if channel == "direct" else None,
                extra_args='--uninstall-dir "C:\\Not\\An\\Uninstall\\Signal"')
            valid = (r.returncode == 0 and "LAUNCHED=1" in r.stdout
                     and "--mode uninstall" not in r.stdout
                     and "Cannot protect the elevated uninstall manifest"
                     not in r.stdout)
            check(f"{channel}: 单独 --uninstall-dir 不是卸载请求", valid,
                  r.stdout.strip())


def test_native_elevation(tmp_path: Path) -> None:
    # 2026-12-12：原签名 `work: Path` 把内部辅助函数的参数名当成了 pytest
    # fixture（pytest 没有 work，报 fixture 'work' not found，整个用例在
    # setup 阶段就 error）。tmp_path 是内置 fixture。
    work = tmp_path
    print("== elevated bootstrapper：真实 wWinMain + 拦截进程启动 ==")
    harness, signed_gate, verify_race = build_harness(work)
    _run_uninstall_argument_matrix(harness, work)

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(signed_gate, root, sha)
        check("未签名构建无显式测试宏时失败关闭",
              r.returncode != 0 and "LAUNCHED=0" in r.stdout, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(harness, root, "0" * 64)
        check("错误摘要拒绝进入解压/启动", r.returncode != 0 and "LAUNCHED=0" in r.stdout,
              r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        setup, original_sha, off_p, len_p = make_case(root)
        blob = bytearray(setup.read_bytes())
        blob[off_p] ^= 0xFF
        replaced_sha = hashlib.sha256(blob[off_p:off_p + len_p]).digest()
        # 保留原 footer 的布局字段，只同步替换后的载荷摘要；预期摘要仍是最初值。
        old_footer = list(struct.unpack(setup_image.FOOTER_FMT,
                                        bytes(blob[-setup_image.FOOTER_SIZE:])))
        old_footer[-1] = replaced_sha
        setup.write_bytes(bytes(blob[:-setup_image.FOOTER_SIZE]) +
                          struct.pack(setup_image.FOOTER_FMT, *old_footer))
        r = run_case(harness, root, original_sha)
        check("同 offset/len 内容替换仍被原摘要拒绝",
              r.returncode != 0 and "LAUNCHED=0" in r.stdout, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        setup, original_sha, _off_p, _len_p = make_case(root)
        blob = bytearray(setup.read_bytes())
        original = b"MZ-harmless-fixture-wizard"
        evil = b"MZ-evil-----fixture-wizard"
        assert len(original) == len(evil)
        at = blob.index(original)
        blob[at:at + len(original)] = evil
        replacement = root / "replacement.exe"
        replacement.write_bytes(blob)
        r = run_case(verify_race, root, original_sha, replacement=replacement)
        valid = (r.returncode == 0 and "LAUNCHED=1" in r.stdout
                 and "VERIFY_HAD_HANDLE=1" in r.stdout
                 and "VERIFY_SHARE_READ_ONLY=1" in r.stdout
                 and "REPLACE_ATTEMPTED=1" in r.stdout
                 and "REPLACE_SUCCEEDED=0" in r.stdout
                 and b"MZ-evil" not in (root / "setup.exe").read_bytes())
        check("验签后替换 Setup/ZIP-W 被持久只读共享句柄阻止", valid, r.stdout.strip())

    for mode, label in (
        ("reparse-root", "随机临时保护根 reparse point"),
        ("reparse-session", "随机临时 session reparse point"),
        # INS-72: previously dead mock branches, now exercised --
        # pre-existing protected root with wrong owner / extra ACE
        # must fail closed.
        ("existing-bad-owner", "既有保护根 owner 不符"),
        ("existing-extra-ace", "既有保护根多余 ACE"),
    ):
        with tempfile.TemporaryDirectory(dir=work) as td:
            root = Path(td)
            _setup, sha, _off, _len = make_case(root)
            r = run_case(harness, root, sha, root_mode=mode)
            valid = r.returncode != 0 and "LAUNCHED=0" in r.stdout
            check(f"拒绝{label}", valid, r.stdout.strip())

    # INS-72: publisher verification failure / wrong publisher
    # must fail closed (mock previously always succeeded with the
    # pinned thumbprint).
    for mode, label in (
        ("verify-fail", "WinVerifyTrust 失败"),
        ("bad-publisher", "发布者指纹与 pin 不符"),
    ):
        with tempfile.TemporaryDirectory(dir=work) as td:
            root = Path(td)
            _setup, sha, _off, _len = make_case(root)
            r = run_case(verify_race, root, sha, root_mode=mode)
            check(f"拒绝{label}",
                  r.returncode != 0 and "LAUNCHED=0" in r.stdout,
                  r.stdout.strip())

    # 2026-12-14：提权直启（Windows「设置→应用→卸载」以提权态直接拉起
    # uninstall.exe，无 --elevated-resume）。旧逻辑会在非 resume 分支建
    # 普通 temp 会话、不传 --elevated --protected-session，导致提权向导
    # 被 validateProtectedSession 以「提权但无受保护会话」误拒。修后必须
    # 建受保护会话并携带该参数，且不得携带 --resume-options。
    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(harness, root, sha, direct="install")
        valid = (r.returncode == 0 and "LAUNCHED=1" in r.stdout
                 and "--elevated --protected-session" in r.stdout
                 and '--resume-options "' not in r.stdout
                 and "SECURITY_QUERIES=2" in r.stdout
                 and "CREATION_SD_VALID=1" in r.stdout
                 and "CREATION_SD_CHECKS=2" in r.stdout
                 and not list((root / "program-data").glob("AuraDSP-Setup-*")))
        check("提权直启安装走受保护会话并携带 --elevated --protected-session",
              valid, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        # 提权直启卸载会按 INS-45 把 uninstall.exe 同目录的清单拷入受保护
        # 会话；fixture 需提供该清单文件。
        (root / "install_manifest.json").write_text(
            '{"installDir":"%s"}' % root.as_posix(), encoding="utf-8")
        r = run_case(harness, root, sha, direct="uninstall")
        valid = (r.returncode == 0 and "LAUNCHED=1" in r.stdout
                 and "--mode uninstall" in r.stdout
                 and "--uninstall-dir" in r.stdout
                 and "--elevated --protected-session" in r.stdout
                 and '--resume-options "' not in r.stdout
                 and not list((root / "program-data").glob("AuraDSP-Setup-*")))
        check("提权直启卸载（设置入口）通并保护清单/会话",
              valid, r.stdout.strip())

    # INS-51：silent/resume 必须等待向导并透传退出码；非 silent 非 resume
    # 保持立即返回 0（源码契约在 test_dart_integrity 中检查）。
    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(harness, root, sha, direct="install",
                     extra_args="--silent", wizard_exit_code=3)
        check("silent 提权直启等待向导并透传退出码 3",
              r.returncode == 3 and "WAITED=1" in r.stdout
              and "LAUNCHED=1" in r.stdout, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(harness, root, sha, wizard_exit_code=2)
        check("elevated resume 等待向导并透传退出码 2",
              r.returncode == 2 and "WAITED=1" in r.stdout
              and "LAUNCHED=1" in r.stdout, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(harness, root, "0" * 64, extra_args="--silent")
        check("silent 早期失败返回 1 且不弹 MessageBox",
              r.returncode == 1 and "MESSAGE=" in r.stdout
              and "MESSAGE=\n" in r.stdout, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        stale = root / "program-data" / "AuraDSP-Setup-Protected"
        stale.mkdir()
        r = run_case(harness, root, sha, existing_mutex=True)
        remaining = [p for p in (root / "program-data").glob("AuraDSP-Setup-*")
                     if p != stale]
        valid = (r.returncode == 0 and "LAUNCHED=1" in r.stdout
                 and str(root / "program-data" / "AuraDSP-Setup-").lower() in r.stdout.lower()
                 and "SECURITY_QUERIES=2" in r.stdout
                 and "REPARSE_QUERIES=2" in r.stdout
                 and "FINAL_PATH_QUERIES=2" in r.stdout
                 and "OWNER_UPDATES=2" in r.stdout
                 and "CREATION_SD_VALID=1" in r.stdout
                 and "CREATION_SD_CHECKS=2" in r.stdout
                 and not remaining
                 and stale.is_dir())
        check("随机 ProgramData 保护会话独立于历史固定目录并在退出后清理",
              valid, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(harness, root, sha, root / "user-writable-session")
        check("外部非保护 session 参数被拒绝",
              r.returncode != 0 and "LAUNCHED=0" in r.stdout, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(harness, root, sha, existing_mutex=True)
        valid = (r.returncode == 0 and "LAUNCHED=1" in r.stdout
                 and "--protected-session" in r.stdout
                 and f"--payload-sha256 \"{sha}\"" in r.stdout.lower()
                 and str(root / "program-data" / "AuraDSP-Setup-").lower() in r.stdout.lower()
                 and "SECURITY_QUERIES=2" in r.stdout
                 and "REPARSE_QUERIES=2" in r.stdout
                 and "FINAL_PATH_QUERIES=2" in r.stdout
                 and "OWNER_UPDATES=2" in r.stdout)
        check("正确摘要仅从新建保护 session 启动", valid, r.stdout.strip())

    # resume 状态摘要钉定（2026-12-09）：夹具文件保持原样、钉定摘要
    # 换成被篡改内容的摘要——等价于状态文件在写出后被改动，提权侧对
    # 受保护副本复算必然不符，必须失败关闭。
    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        tampered_sha = hashlib.sha256(
            '{"installDir":"C:\\\\Evil"}'.encode("utf-8")).hexdigest()
        r = run_case(harness, root, sha, resume_sha=tampered_sha)
        check("resume 状态摘要不符（内容被篡改）拒绝启动",
              r.returncode != 0 and "LAUNCHED=0" in r.stdout, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        _setup, sha, _off, _len = make_case(root)
        r = run_case(harness, root, sha, resume_sha="omit")
        check("resume 状态摘要参数缺失拒绝启动",
              r.returncode != 0 and "LAUNCHED=0" in r.stdout, r.stdout.strip())

    with tempfile.TemporaryDirectory(dir=work) as td:
        root = Path(td)
        setup, sha, off_p, len_p = make_case(root)
        original_image = setup.read_bytes()
        uninstall = root / "uninstall.exe"
        setup.rename(uninstall)
        (root / "install_manifest.json").write_text(
            '{"version":"1.0.0","installDir":"C:\\\\AuraDSP"}', encoding="utf-8")
        captured_image = root / "captured-setup-image.exe"
        r = run_case(harness, root, sha, setup_path=uninstall,
                     capture=captured_image)
        sessions = list((root / "program-data").glob("AuraDSP-Setup-*"))
        image_bytes = (captured_image.read_bytes()
                       if captured_image.is_file() else b"")
        image = Path(re.search(r'--setup-exe "([^"]+)"', r.stdout).group(1)) \
            if re.search(r'--setup-exe "([^"]+)"', r.stdout) else None
        layout_ok = False
        if image_bytes:
            footer = struct.unpack(setup_image.FOOTER_FMT,
                                   image_bytes[-setup_image.FOOTER_SIZE:])
            layout_ok = (footer[0] == setup_image.FOOTER_MAGIC
                         and footer[5] == off_p and footer[6] == len_p
                         and footer[3] + footer[4] == off_p
                         and off_p + len_p + setup_image.FOOTER_SIZE == len(image_bytes))
        valid = (not sessions
                 and r.returncode == 0 and "LAUNCHED=1" in r.stdout
                 and image_bytes == original_image and layout_ok
                 and image is not None
                 and "--setup-exe " in r.stdout
                 and "--mode uninstall" in r.stdout
                 # INS-45: wizard verifies manifest.installDir
                 # against the original uninstall.exe directory
                 and f'--uninstall-dir "{root}"' in r.stdout)
        check("卸载启动复制 protected 完整 Setup 映像并在向导退出后清理会话",
              valid, r.stdout.strip())


DART_TEST = r'''
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:auradsp_setup/src/args.dart';
import 'package:auradsp_setup/src/engine/models.dart';
import 'package:auradsp_setup/src/engine/payload.dart';
import 'package:auradsp_setup/src/engine/win32.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const root = r'C:\Temp\AuraDSP-Setup-0123456789abcdef0123456789abcdef';
  const session = r'C:\Temp\AuraDSP-Setup-0123456789abcdef0123456789abcdef\abc-123';
  const goodSddl = 'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)';

  SetupArgs args() => SetupArgs.parse([
        '--elevated', '--session-dir', session,
        '--protected-session', session,
        '--setup-exe', '$session\\setup-image.exe',
        '--resume-options', '$session\\resume_options.json',
      ]);
  ProtectedDirectoryAttributes fixture(String path,
          {String sddl = goodSddl, bool reparse = false}) =>
      ProtectedDirectoryAttributes(
        finalPath: path,
        securityDescriptor: sddl,
        isReparsePoint: reparse,
      );
  ProtectedDirectoryAttributes goodInspector(String path) => fixture(path);

  test('提权 UI 复核根与 session 的真实安全描述符和最终路径', () {
    expect(() => args().validateProtectedSession(inspector: goodInspector),
        returnsNormally);
    // 等价序列化：十六进制权限、原始 SID、OICIID 继承标记都表示同一 ACL。
    const equivalent =
        'O:S-1-5-32-544D:PAI(A;OICIID;0x1f01ff;;;S-1-5-18)'
        '(A;OICIID;0x001F01FF;;;S-1-5-32-544)';
    expect(
      () => args().validateProtectedSession(
        inspector: (path) => fixture(path, sddl: equivalent),
      ),
      returnsNormally,
    );
    expect(
      () => args().validateProtectedSession(
        inspector: (path) => fixture(path,
            sddl: path == root
                ? 'O:S-1-5-21-1-2-3-1000D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'
                : goodSddl),
      ),
      throwsStateError,
    );
    expect(
      () => args().validateProtectedSession(
        inspector: (path) => fixture(path,
            sddl: '$goodSddl(A;OICI;FA;;;BU)'),
      ),
      throwsStateError,
    );
    expect(
      () => args().validateProtectedSession(
        inspector: (path) => fixture(path, reparse: path == session),
      ),
      throwsStateError,
    );
    expect(
      () => args().validateProtectedSession(
        inspector: (path) => ProtectedDirectoryAttributes(
          finalPath: path == session ? r'C:\Users\Public\setup' : path,
          securityDescriptor: goodSddl,
        ),
      ),
      throwsStateError,
    );

    final bad = SetupArgs.parse([
      '--elevated', '--session-dir', r'C:\Users\Public\setup',
      '--protected-session', session,
    ]);
    expect(() => bad.validateProtectedSession(inspector: goodInspector),
        throwsStateError);
  });

  test('同一只读共享句柄复制并摘要载荷段', () async {
    final dir = await Directory.systemTemp.createTemp('auradsp-payload-sha-');
    try {
      final file = File('${dir.path}/setup.exe');
      final zip = File('${dir.path}/payload.zip');
      final payload = List<int>.generate(4096, (i) => (i * 31) & 0xff);
      await file.writeAsBytes(
          [...List<int>.filled(19, 7), ...payload, ...List<int>.filled(9, 3)]);
      final expected = sha256.convert(payload).toString();
      await verifyAndSlicePayload(
          file.path, 19, payload.length, expected, zip.path);
      expect(sha256.convert(await zip.readAsBytes()).toString(), expected);
      await expectLater(
        verifyAndSlicePayload(file.path, 19, payload.length, '0' * 64, zip.path),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        verifyAndSlicePayload(file.path, 19, payload.length, null, zip.path),
        throwsA(isA<StateError>()),
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('卸载器复制 protected 完整 Setup 映像且不信任原路径', () async {
    final dir = await Directory.systemTemp.createTemp('auradsp-uninstaller-');
    try {
      final original = File('${dir.path}/setup.exe');
      final protectedDir = await Directory('${dir.path}/protected').create();
      final protectedImage = File('${protectedDir.path}/setup-image.exe');
      final zip = File('${dir.path}/payload.zip');
      final uninstaller = File('${dir.path}/uninstall.exe');
      final bootstrapper = <int>[0x4d, 0x5a, ...List<int>.filled(61, 7)];
      final wizard = List<int>.generate(257, (i) => (i * 17) & 0xff);
      final payload = List<int>.generate(4096, (i) => (i * 31) & 0xff);
      final offW = bootstrapper.length;
      final offP = offW + wizard.length;
      final footer = ByteData(80);
      for (var i = 0; i < 8; i++) {
        footer.setUint8(i, 'AURASTP1'.codeUnitAt(i));
      }
      footer.setUint32(8, 1, Endian.little);
      footer.setUint64(16, offW, Endian.little);
      footer.setUint64(24, wizard.length, Endian.little);
      footer.setUint64(32, offP, Endian.little);
      footer.setUint64(40, payload.length, Endian.little);
      final digest = sha256.convert(payload);
      for (var i = 0; i < digest.bytes.length; i++) {
        footer.setUint8(48 + i, digest.bytes[i]);
      }
      final fullImage = <int>[
        ...bootstrapper,
        ...wizard,
        ...payload,
        ...footer.buffer.asUint8List(),
      ];
      await original.writeAsBytes(fullImage);
      await protectedImage.writeAsBytes(fullImage, flush: true);
      final setupArgs = SetupArgs.parse([
        '--setup-exe', protectedImage.path,
        '--payload-off', '$offP',
        '--payload-len', '${payload.length}',
      ]);
      await verifyAndSlicePayload(setupArgs.setupExe!, offP, payload.length,
          digest.toString(), zip.path);

      // 载荷句柄关闭后，即使原始 Setup 被替换也只能复制 protected 映像。
      await original.writeAsBytes(List<int>.filled(fullImage.length, 0xa5));
      await copyProtectedSetupUninstaller(
          setupArgs.setupExe!, uninstaller.path);

      final actual = await uninstaller.readAsBytes();
      expect(actual, orderedEquals(fullImage));
      final actualFooter = ByteData.sublistView(
          Uint8List.fromList(actual), actual.length - 80);
      expect(String.fromCharCodes(actualFooter.buffer.asUint8List(
          actualFooter.offsetInBytes, 8)), 'AURASTP1');
      expect(actualFooter.getUint64(32, Endian.little), offP);
      expect(actualFooter.getUint64(40, Endian.little), payload.length);
      expect(offP + payload.length + 80, actual.length);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('可信清单在任何目标写入前拒绝清单外/重复/摘要不一致条目', () async {
    final dir = await Directory.systemTemp.createTemp('auradsp-manifest-');
    try {
      final dest = Directory('${dir.path}/install');
      final zip = File('${dir.path}/payload.zip');
      final archive = Archive()
        ..addFile(ArchiveFile('payload/ok.txt', 2, 'ok'.codeUnits))
        ..addFile(ArchiveFile('payload/evil.txt', 4, 'evil'.codeUnits));
      await zip.writeAsBytes(ZipEncoder().encode(archive));
      final trusted = <ManifestFile>[
        ManifestFile(
            path: 'ok.txt', size: 2, sha256: sha256.convert('ok'.codeUnits).toString()),
      ];
      await expectLater(
        extractPayload(zip.path, dest.path,
            include: (_) => false, trustedFiles: trusted),
        throwsStateError,
      );
      expect(File('${dest.path}/ok.txt').existsSync(), isFalse);
      expect(File('${dest.path}/evil.txt').existsSync(), isFalse);

      final duplicate = Archive()
        ..addFile(ArchiveFile('payload/ok.txt', 2, 'ok'.codeUnits))
        ..addFile(ArchiveFile('payload/OK.txt', 2, 'ok'.codeUnits));
      await zip.writeAsBytes(ZipEncoder().encode(duplicate));
      await expectLater(
        extractPayload(zip.path, dest.path,
            include: (_) => true, trustedFiles: trusted),
        throwsStateError,
      );
      expect(File('${dest.path}/ok.txt').existsSync(), isFalse);

      final badDigest = Archive()
        ..addFile(ArchiveFile('payload/ok.txt', 2, 'OK'.codeUnits));
      await zip.writeAsBytes(ZipEncoder().encode(badDigest));
      await expectLater(
        extractPayload(zip.path, dest.path,
            include: (_) => true, trustedFiles: trusted),
        throwsStateError,
      );
      expect(File('${dest.path}/ok.txt').existsSync(), isFalse);

      final validArchive = Archive()
        ..addFile(ArchiveFile('payload/ok.txt', 2, 'ok'.codeUnits));
      await zip.writeAsBytes(ZipEncoder().encode(validArchive));
      final missing = <ManifestFile>[
        ...trusted,
        ManifestFile(path: 'missing.txt', size: 0, sha256: '0' * 64),
      ];
      await expectLater(
        extractPayload(zip.path, dest.path,
            include: (_) => true, trustedFiles: missing),
        throwsStateError,
      );
      expect(File('${dest.path}/ok.txt').existsSync(), isFalse);

      final badSize = <ManifestFile>[
        ManifestFile(
            path: 'ok.txt', size: 3, sha256: trusted.single.sha256),
      ];
      await expectLater(
        extractPayload(zip.path, dest.path,
            include: (_) => true, trustedFiles: badSize),
        throwsStateError,
      );
      expect(File('${dest.path}/ok.txt').existsSync(), isFalse);
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
'''


def test_dart_integrity() -> None:
    print("== wizard：原摘要参数、保护 session、切片前复核 ==")
    engine = (WIZARD / "lib" / "src" / "engine" / "install_engine.dart").read_text(
        encoding="utf-8")
    check("安装引擎卸载器只复制 protected Setup 映像",
          "await copyProtectedSetupUninstaller(" in engine
          and "copyRunningWizardUninstaller" not in engine
          and "File(args.setupExe!).copy" not in engine)
    app = (WIZARD / "lib" / "src" / "app.dart").read_text(encoding="utf-8")
    check("向导提权参数钉定 resume 状态摘要",
          "--resume-options-sha256" in app
          and "sha256.convert(utf8.encode(stateText))" in app)
    # INS-59 后口径更强：正文优先 -EncodedCommand 不落盘；过长才
    # 落盘且 session 优先、随机名（共享临时目录仅无 session 兜底）。
    check("清理脚本优先不落盘，落盘时 session 优先且随机名",
          "cleanupFitsEncodedCommand(body)" in app
          and "spawnHiddenCleanupScript(body)" in app
          and "session.isNotEmpty" in app
          and "cleanup-$pid-" in app)
    boot = (BOOTSTRAPPER_DIR / "bootstrapper.cpp").read_text(encoding="utf-8")
    check("引导壳提权通道强制 resume 状态摘要",
          "--resume-options-sha256" in boot
          and "Missing or invalid resume options SHA256" in boot
          and "memcmp(stateSha, expectedResumeSha, 32)" in boot)
    check("引导壳 silent/resume 等待并透传向导退出码",
          "HasSilentFlag" in boot
          and "GetExitCodeProcess(pi.hProcess, &code)" in boot
          and "return haveWizardExitCode ? wizardExitCode : 1;" in boot)
    check("引导壳非 silent 非 resume 立即返回 0",
          "else if (silent)" in boot and "return 0;" in boot)
    main_dart = (WIZARD / "lib" / "main.dart").read_text(encoding="utf-8")
    check("向导 silent 致命错误直接退出 1",
          "args.silentLike" in main_dart and "exit(kExitFailure)" in main_dart)
    probe = WIZARD / "test" / "_task3_elevation_integrity_test.dart"
    probe.write_text(DART_TEST, encoding="utf-8")
    try:
        r = subprocess.run(
            [sys.executable, str(ENV_SANITIZER), "flutter", "test", str(probe)],
            cwd=WIZARD, capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=240)
        check("Dart 提权完整性行为测试", r.returncode == 0,
              (r.stdout + r.stderr).strip())
    finally:
        probe.unlink(missing_ok=True)


def main() -> int:
    # INS-14-3：环境不具备（非 Windows / 缺工具链）是 SKIP 不是
    # FAIL——旧口径在 Linux CI 上恒红，纯噪音且掩盖真失败。
    if os.name != "nt":
        print("SKIP: 本测试需要 Windows/MSVC；不执行真实提权或安装。")
        return 0
    if not shutil.which("cmake") or not shutil.which("flutter"):
        print("SKIP: 需要 cmake 与 flutter。")
        return 0
    with tempfile.TemporaryDirectory(prefix="auradsp-elevation-test-") as td:
        work = Path(td)
        try:
            test_native_elevation(work)
        except (subprocess.CalledProcessError, RuntimeError) as exc:
            check("native harness 构建/运行", False, str(exc))
    test_dart_integrity()
    print("ALL PASS" if not FAILURES else "FAILURES: " + ", ".join(FAILURES))
    return 0 if not FAILURES else 1


if __name__ == "__main__":
    raise SystemExit(main())
