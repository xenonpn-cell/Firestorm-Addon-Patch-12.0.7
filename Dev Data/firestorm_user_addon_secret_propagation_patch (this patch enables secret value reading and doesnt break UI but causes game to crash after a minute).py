#!/usr/bin/env python3
"""Scoped live-process secret-context propagation patch for Firestorm WoW 12.0.7.

This experiment targets the 97 live-code sites that compare the shared context-
propagation byte (RVA 0x4857536) with zero before copying a secret flag.

At every site, the original 7-byte CMP is replaced with CALL rel32 + NOP NOP.
The shared helper preserves RDX and returns the same ZF result as the original
CMP for all non-allowlisted provenance labels. For an exact verified user
AddOn name in A30, it returns ZF=1, behaving as though the propagation byte
were zero only for that AddOn execution context. It does not modify the global
propagation byte or the Policy 1 / Policy 2 access predicates.

LIVE PROCESS ONLY: executable bytes are read and changed only through the
current process handle. The on-disk executable is never opened or read.

Commands:
  py -3 firestorm_user_addon_secret_propagation_patch.py check
  py -3 firestorm_user_addon_secret_propagation_patch.py apply --yes
  py -3 firestorm_user_addon_secret_propagation_patch.py restore

IMPORTANT:
- Restart WoW before applying if the previous dual-policy patch is installed.
  The script refuses to run with the old Policy 1 or Policy 2 detours present.
- Run with the client idle. The code writes are not atomic and no threads are
  suspended; a concurrent execution race remains during installation.
- A process restart discards the patch and helper allocation automatically.
- This is a build-specific experiment. It aborts unless all 97 expected live
  CMP sites and their flag-consuming instructions match the captured build.
"""

import argparse
import ctypes
import json
import os
import struct
import sys
import traceback
from datetime import datetime
from ctypes import wintypes

# --------------------------- Captured build ----------------------------
PROCESS_NAME = "WoW 12.0.7 - Firestorm.exe"
KNOWN_IMAGE_BASE = 0x140000000
MIN_IMAGE_SIZE = 0x6C4E000

# All addresses below are RVAs relative to the current live module base.
PROP_RVA = 0x4857536             # 0x144857536 at base 0x140000000
A30_RVA = 0x43A7A30              # 0x1443A7A30
A48_RVA = 0x43A7A48              # logged only; intentionally not an auth fallback
GLOBAL_PROP_SOURCE_RVA = 0x35B5C63  # old global virtual.py source byte

POLICY1_RVA = 0x33B84E0
POLICY1_SIGNATURE = bytes.fromhex(
    "48 83 EC 28 4C 8B D1 E8 A4 FD FF FF 80 78 09 00"
)
POLICY1_PATCH_RVA = 0x33B8503
POLICY1_PATCH_ORIGINAL = bytes.fromhex(
    "48 83 3D 25 F5 FE 00 00 0F 94 C0 84 C0 75 07"
)

POLICY2_RVA = 0x33BB250
POLICY2_PREFIX = bytes.fromhex(
    "48 83 EC 28 4C 8B D9 E8 34 D0 FF FF 4C 8B D0 "
    "80 78 09 00 74 20 49 8B 4B 40 0F BE 51 24 85 D2 "
    "74 36 83 FA 01 75 0F"
)
POLICY2_PATCH_RVA = 0x33BB276
POLICY2_PATCH_ORIGINAL = bytes.fromhex(
    "48 83 3D B2 C7 FE 00 00 0F 94 C0 84 C0 74 22"
)

# Captured live .text references to cmp byte ptr [rip+PROP_RVA], 0.
# The site at 0x33C2FFA straddles a 4 KiB page boundary; scan and patch code
# using exact byte ranges, not page-local pattern matching.
EXPECTED_SITE_RVAS = (
    0x33B6C45, 0x33B6CD8, 0x33B8394, 0x33B8BDD, 0x33B913B,
    0x33B9284, 0x33B9320, 0x33B9B01, 0x33B9E4C, 0x33BA014,
    0x33BA09A, 0x33BA174, 0x33BA1FE, 0x33BA2F8, 0x33BA42A,
    0x33BA524, 0x33BA649, 0x33BA729, 0x33BACE0, 0x33BB396,
    0x33BB56F, 0x33BBBF3, 0x33BBC78, 0x33BBC91, 0x33BBCE0,
    0x33BBCF3, 0x33BC8AE, 0x33BCDF4, 0x33BCEB8, 0x33BD030,
    0x33BD605, 0x33BD693, 0x33BD723, 0x33BD7B6, 0x33BD8BB,
    0x33BD949, 0x33BD9DC, 0x33BDAAD, 0x33BE251, 0x33BE32B,
    0x33BE3DC, 0x33BE3F7, 0x33BE496, 0x33BE5B1, 0x33BE6DA,
    0x33BE7AB, 0x33BEBA1, 0x33BEC54, 0x33BED3C, 0x33BEEC2,
    0x33BF072, 0x33BF664, 0x33BF714, 0x33BFB39, 0x33BFD96,
    0x33BFDC2, 0x33BFF04, 0x33BFF47, 0x33BFFD2, 0x33C005B,
    0x33C0144, 0x33C0296, 0x33C04F7, 0x33C059D, 0x33C0666,
    0x33C0B4E, 0x33C0C06, 0x33C0D4C, 0x33C0F16, 0x33C202F,
    0x33C20B8, 0x33C21A1, 0x33C22F6, 0x33C2566, 0x33C2606,
    0x33C26D6, 0x33C2B35, 0x33C2C36, 0x33C2C92, 0x33C2FFA,
    0x33C3054, 0x33C324A, 0x33C331E, 0x33C3466, 0x33C349B,
    0x33C3E72, 0x33C3EA6, 0x33C3EF2, 0x33C3F7A, 0x33C3FAE,
    0x33C4031, 0x33C45D5, 0x33C4A54, 0x33C4B73, 0x33C5A72,
    0x33C65F2, 0x33CD0F9,
)

SCAN_START_RVA = 0x33B6000
SCAN_END_RVA = 0x33D2000  # exclusive; continuous scan includes page-crossing sites
SITE_LENGTH = 7

USER_ADDON_ALLOWLIST = (
    "Max_Camera_Distance",
    "BagBrother",
    "Bagnon",
    "Bagnon_Bank",
    "Bagnon_Config",
    "Bagnon_GuildBank",
    "BetterBlizzFrames",
    "BetterBlizzPlates",
    "FirestormWaittnbleed",
    "MiniCC",
    "sArena_Reloaded",
    "SecretContextProbe",
    "SecretGateTest",
)

# ------------------------------ Win32 ----------------------------------
PAGE_SIZE = 0x1000
PAGE_NOACCESS = 0x01
PAGE_READONLY = 0x02
PAGE_READWRITE = 0x04
PAGE_EXECUTE = 0x10
PAGE_EXECUTE_READ = 0x20
PAGE_EXECUTE_READWRITE = 0x40
PAGE_EXECUTE_WRITECOPY = 0x80
PAGE_GUARD = 0x100
MEM_COMMIT = 0x1000
MEM_RESERVE_COMMIT = 0x3000
MEM_RELEASE = 0x8000
PROCESS_QUERY_INFORMATION = 0x0400
PROCESS_VM_OPERATION = 0x0008
PROCESS_VM_READ = 0x0010
PROCESS_VM_WRITE = 0x0020
TH32CS_SNAPPROCESS = 0x00000002
TH32CS_SNAPMODULE = 0x00000008
TH32CS_SNAPMODULE32 = 0x00000010
INVALID_HANDLE_VALUE = ctypes.c_void_p(-1).value
EXECUTABLE_PROTECTIONS = {
    PAGE_EXECUTE, PAGE_EXECUTE_READ, PAGE_EXECUTE_READWRITE, PAGE_EXECUTE_WRITECOPY
}

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
LOG_PATH = os.path.join(SCRIPT_DIR, "firestorm_user_addon_secret_propagation_patch_output.txt")
STATE_PATH = os.path.join(SCRIPT_DIR, "firestorm_user_addon_secret_propagation_patch_state.json")

kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)


class PROCESSENTRY32W(ctypes.Structure):
    _fields_ = [
        ("dwSize", wintypes.DWORD), ("cntUsage", wintypes.DWORD),
        ("th32ProcessID", wintypes.DWORD), ("th32DefaultHeapID", ctypes.c_size_t),
        ("th32ModuleID", wintypes.DWORD), ("cntThreads", wintypes.DWORD),
        ("th32ParentProcessID", wintypes.DWORD), ("pcPriClassBase", wintypes.LONG),
        ("dwFlags", wintypes.DWORD), ("szExeFile", wintypes.WCHAR * 260),
    ]


class MODULEENTRY32W(ctypes.Structure):
    _fields_ = [
        ("dwSize", wintypes.DWORD), ("th32ModuleID", wintypes.DWORD),
        ("th32ProcessID", wintypes.DWORD), ("GlblcntUsage", wintypes.DWORD),
        ("ProccntUsage", wintypes.DWORD), ("modBaseAddr", ctypes.c_void_p),
        ("modBaseSize", wintypes.DWORD), ("hModule", ctypes.c_void_p),
        ("szModule", wintypes.WCHAR * 256), ("szExePath", wintypes.WCHAR * 260),
    ]


class MEMORY_BASIC_INFORMATION64(ctypes.Structure):
    _fields_ = [
        ("BaseAddress", ctypes.c_void_p), ("AllocationBase", ctypes.c_void_p),
        ("AllocationProtect", wintypes.DWORD), ("PartitionId", wintypes.WORD),
        ("RegionSize", ctypes.c_size_t), ("State", wintypes.DWORD),
        ("Protect", wintypes.DWORD), ("Type", wintypes.DWORD),
    ]


class FILETIME(ctypes.Structure):
    _fields_ = [("dwLowDateTime", wintypes.DWORD), ("dwHighDateTime", wintypes.DWORD)]


kernel32.CreateToolhelp32Snapshot.argtypes = [wintypes.DWORD, wintypes.DWORD]
kernel32.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
kernel32.Process32FirstW.argtypes = [wintypes.HANDLE, ctypes.POINTER(PROCESSENTRY32W)]
kernel32.Process32FirstW.restype = wintypes.BOOL
kernel32.Process32NextW.argtypes = [wintypes.HANDLE, ctypes.POINTER(PROCESSENTRY32W)]
kernel32.Process32NextW.restype = wintypes.BOOL
kernel32.Module32FirstW.argtypes = [wintypes.HANDLE, ctypes.POINTER(MODULEENTRY32W)]
kernel32.Module32FirstW.restype = wintypes.BOOL
kernel32.Module32NextW.argtypes = [wintypes.HANDLE, ctypes.POINTER(MODULEENTRY32W)]
kernel32.Module32NextW.restype = wintypes.BOOL
kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
kernel32.OpenProcess.restype = wintypes.HANDLE
kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
kernel32.CloseHandle.restype = wintypes.BOOL
kernel32.GetProcessTimes.argtypes = [
    wintypes.HANDLE, ctypes.POINTER(FILETIME), ctypes.POINTER(FILETIME),
    ctypes.POINTER(FILETIME), ctypes.POINTER(FILETIME)
]
kernel32.GetProcessTimes.restype = wintypes.BOOL
kernel32.ReadProcessMemory.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p, ctypes.c_void_p,
    ctypes.c_size_t, ctypes.POINTER(ctypes.c_size_t)
]
kernel32.ReadProcessMemory.restype = wintypes.BOOL
kernel32.WriteProcessMemory.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p, ctypes.c_void_p,
    ctypes.c_size_t, ctypes.POINTER(ctypes.c_size_t)
]
kernel32.WriteProcessMemory.restype = wintypes.BOOL
kernel32.VirtualQueryEx.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p,
    ctypes.POINTER(MEMORY_BASIC_INFORMATION64), ctypes.c_size_t
]
kernel32.VirtualQueryEx.restype = ctypes.c_size_t
kernel32.VirtualProtectEx.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p, ctypes.c_size_t,
    wintypes.DWORD, ctypes.POINTER(wintypes.DWORD)
]
kernel32.VirtualProtectEx.restype = wintypes.BOOL
kernel32.VirtualAllocEx.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p, ctypes.c_size_t, wintypes.DWORD, wintypes.DWORD
]
kernel32.VirtualAllocEx.restype = ctypes.c_void_p
kernel32.VirtualFreeEx.argtypes = [wintypes.HANDLE, ctypes.c_void_p, ctypes.c_size_t, wintypes.DWORD]
kernel32.VirtualFreeEx.restype = wintypes.BOOL
kernel32.FlushInstructionCache.argtypes = [wintypes.HANDLE, ctypes.c_void_p, ctypes.c_size_t]
kernel32.FlushInstructionCache.restype = wintypes.BOOL

LOG = []
PROTECTED_READS = 0
PROTECTED_READ_RESTORES = 0
PROTECTED_WRITE_RESTORES = 0


def log(message):
    line = str(message)
    print(line, flush=True)
    if len(LOG) < 10000:
        LOG.append(line)


def save_log():
    try:
        with open(LOG_PATH, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(LOG) + "\n")
        print(f"Log saved: {LOG_PATH}", flush=True)
    except Exception as exc:
        print(f"Could not save log: {exc}", flush=True)


def winerr(prefix):
    return f"{prefix} (WinError {ctypes.get_last_error()})"


def discover_process():
    snap = kernel32.CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
    if snap == INVALID_HANDLE_VALUE:
        raise OSError(winerr("CreateToolhelp32Snapshot(process) failed"))
    matches = []
    try:
        ent = PROCESSENTRY32W()
        ent.dwSize = ctypes.sizeof(ent)
        ok = kernel32.Process32FirstW(snap, ctypes.byref(ent))
        while ok:
            if ent.szExeFile.lower() == PROCESS_NAME.lower():
                matches.append((int(ent.th32ProcessID), int(ent.cntThreads)))
            ok = kernel32.Process32NextW(snap, ctypes.byref(ent))
    finally:
        kernel32.CloseHandle(snap)
    if not matches:
        raise RuntimeError(f"Running process not found: {PROCESS_NAME}")
    matches.sort(key=lambda x: (x[1], x[0]))
    return matches, matches[-1][0]


def find_main_module(pid):
    snap = kernel32.CreateToolhelp32Snapshot(TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, pid)
    if snap == INVALID_HANDLE_VALUE:
        raise OSError(winerr("CreateToolhelp32Snapshot(module) failed"))
    found = None
    try:
        ent = MODULEENTRY32W()
        ent.dwSize = ctypes.sizeof(ent)
        ok = kernel32.Module32FirstW(snap, ctypes.byref(ent))
        while ok:
            if ent.szModule.lower() == PROCESS_NAME.lower():
                found = (int(ent.modBaseAddr or 0), int(ent.modBaseSize), ent.szExePath)
                break
            ok = kernel32.Module32NextW(snap, ctypes.byref(ent))
    finally:
        kernel32.CloseHandle(snap)
    if not found or not found[0]:
        raise RuntimeError("Could not find the live main module")
    return found


def query_mbi(handle, address):
    mbi = MEMORY_BASIC_INFORMATION64()
    n = kernel32.VirtualQueryEx(
        handle, ctypes.c_void_p(address), ctypes.byref(mbi), ctypes.sizeof(mbi)
    )
    if not n:
        raise OSError(winerr(f"VirtualQueryEx failed at 0x{address:016X}"))
    return mbi


def rpm(handle, address, size):
    buf = ctypes.create_string_buffer(size)
    got = ctypes.c_size_t(0)
    ctypes.set_last_error(0)
    ok = kernel32.ReadProcessMemory(
        handle, ctypes.c_void_p(address), buf, size, ctypes.byref(got)
    )
    if not ok or got.value != size:
        return None, got.value, ctypes.get_last_error()
    return buf.raw, got.value, 0


def restore_protection(handle, page, original, label):
    first_error = 0
    old = wintypes.DWORD(0)
    ok = kernel32.VirtualProtectEx(
        handle, ctypes.c_void_p(page), PAGE_SIZE, original, ctypes.byref(old)
    )
    if not ok:
        first_error = ctypes.get_last_error()
    try:
        observed = int(query_mbi(handle, page).Protect)
    except Exception:
        observed = -1
    if ok and observed == original:
        return
    retry_old = wintypes.DWORD(0)
    retry_ok = kernel32.VirtualProtectEx(
        handle, ctypes.c_void_p(page), PAGE_SIZE, original, ctypes.byref(retry_old)
    )
    try:
        observed_retry = int(query_mbi(handle, page).Protect)
    except Exception:
        observed_retry = -1
    if not retry_ok or observed_retry != original:
        raise RuntimeError(
            f"CRITICAL: {label} protection restore failed page=0x{page:016X} "
            f"original=0x{original:X} verify=0x{observed:X} "
            f"retry=0x{observed_retry:X} first_error={first_error}"
        )


def read_exact(handle, address, size):
    """Read only from the live process; temporarily unlock protected pages."""
    global PROTECTED_READS, PROTECTED_READ_RESTORES
    if size < 0:
        raise ValueError("Negative read size")
    out = bytearray()
    pos = address
    left = size
    while left:
        page = pos & ~(PAGE_SIZE - 1)
        amount = min(left, PAGE_SIZE - (pos - page))
        mbi = query_mbi(handle, pos)
        if int(mbi.State) != MEM_COMMIT:
            raise OSError(f"Address 0x{pos:016X} is not committed")
        protect = int(mbi.Protect)
        if protect & PAGE_GUARD:
            raise OSError(f"Refusing PAGE_GUARD page 0x{page:016X}; guard semantics are unsafe")
        data, got, err = rpm(handle, pos, amount)
        if data is None:
            alloc_protect = int(mbi.AllocationProtect) & 0xFF
            base_protect = protect & 0xFF
            executable = base_protect in EXECUTABLE_PROTECTIONS or alloc_protect in EXECUTABLE_PROTECTIONS
            temporary = PAGE_EXECUTE_READ if executable else PAGE_READONLY
            old = wintypes.DWORD(0)
            log(
                f"TEMP-READ page=0x{page:016X} current=0x{protect:X} "
                f"allocation=0x{int(mbi.AllocationProtect):X} temp=0x{temporary:X}"
            )
            if not kernel32.VirtualProtectEx(
                handle, ctypes.c_void_p(page), PAGE_SIZE, temporary, ctypes.byref(old)
            ):
                raise OSError(winerr(f"Could not unlock page 0x{page:016X}"))
            original = int(old.value)
            PROTECTED_READS += 1
            try:
                if original != protect or (original & PAGE_GUARD):
                    raise RuntimeError(
                        f"Page changed concurrently at 0x{page:016X}: "
                        f"queried=0x{protect:X} old=0x{original:X}"
                    )
                data2, got2, err2 = rpm(handle, pos, amount)
                if data2 is None:
                    raise OSError(
                        f"Read still failed at 0x{pos:016X} bytes={got2}/{amount} WinError={err2}"
                    )
            finally:
                restore_protection(handle, page, original, "protected read")
                PROTECTED_READ_RESTORES += 1
                log(f"READ-PROTECTION RESTORED page=0x{page:016X} exact=0x{original:X} verified")
            data = data2
        out.extend(data)
        pos += amount
        left -= amount
    return bytes(out)


def write_exact(handle, address, data):
    buf = ctypes.create_string_buffer(data, len(data))
    wrote = ctypes.c_size_t(0)
    ok = kernel32.WriteProcessMemory(
        handle, ctypes.c_void_p(address), buf, len(data), ctypes.byref(wrote)
    )
    if not ok or wrote.value != len(data):
        raise OSError(winerr(
            f"WriteProcessMemory address=0x{address:016X} wrote={wrote.value}/{len(data)}"
        ))


def protected_write_range(handle, address, data, expected_before=None, label="code write"):
    """Write a range, handling page-crossing sites and exact per-page restore."""
    global PROTECTED_WRITE_RESTORES
    if expected_before is not None:
        observed = read_exact(handle, address, len(expected_before))
        if observed != expected_before:
            raise RuntimeError(
                f"Pre-write bytes changed at 0x{address:016X}: "
                f"observed={observed.hex(' ')} expected={expected_before.hex(' ')}"
            )

    first_page = address & ~(PAGE_SIZE - 1)
    last_page = (address + len(data) - 1) & ~(PAGE_SIZE - 1)
    pages = list(range(first_page, last_page + 1, PAGE_SIZE))
    changed = []
    error = None
    try:
        for page in pages:
            mbi = query_mbi(handle, page)
            if int(mbi.State) != MEM_COMMIT:
                raise RuntimeError(f"Patch page is not committed: 0x{page:016X}")
            old_protect_now = int(mbi.Protect)
            if old_protect_now & PAGE_GUARD:
                raise RuntimeError(f"Refusing to write PAGE_GUARD page 0x{page:016X}")
            if (old_protect_now & 0xFF) not in EXECUTABLE_PROTECTIONS:
                raise RuntimeError(
                    f"Patch page not executable at 0x{page:016X}: Protect=0x{old_protect_now:X}"
                )
            old = wintypes.DWORD(0)
            if not kernel32.VirtualProtectEx(
                handle, ctypes.c_void_p(page), PAGE_SIZE,
                PAGE_EXECUTE_READWRITE, ctypes.byref(old)
            ):
                raise OSError(winerr(f"Could not unlock code page 0x{page:016X} for writing"))
            original = int(old.value)
            # Record immediately after a successful protect call so even a
            # concurrent-protection mismatch is restored in the finally block.
            changed.append((page, original))
            if original != old_protect_now:
                raise RuntimeError(
                    f"Protection changed concurrently at 0x{page:016X}: "
                    f"query=0x{old_protect_now:X} old=0x{original:X}"
                )
        write_exact(handle, address, data)
        if read_exact(handle, address, len(data)) != data:
            raise RuntimeError(f"Write verification failed at 0x{address:016X}")
        if not kernel32.FlushInstructionCache(handle, ctypes.c_void_p(address), len(data)):
            raise OSError(winerr("FlushInstructionCache failed"))
    except Exception as exc:
        error = exc
    finally:
        restore_errors = []
        for page, original in reversed(changed):
            try:
                restore_protection(handle, page, original, label)
                PROTECTED_WRITE_RESTORES += 1
                log(f"WRITE-PROTECTION RESTORED page=0x{page:016X} exact=0x{original:X} verified")
            except Exception as exc:
                restore_errors.append(str(exc))
        if restore_errors:
            raise RuntimeError("; ".join(restore_errors)) from error
    if error:
        raise error


def read_cstring(handle, address, limit=96):
    if not address:
        return "<NULL>"
    try:
        out = bytearray()
        pos = address
        while len(out) < limit:
            page_left = PAGE_SIZE - (pos & (PAGE_SIZE - 1))
            amount = min(16, page_left, limit - len(out))
            chunk = read_exact(handle, pos, amount)
            nul = chunk.find(b"\x00")
            if nul >= 0:
                out.extend(chunk[:nul])
                break
            out.extend(chunk)
            pos += amount
        return bytes(out).decode("ascii", "replace")
    except Exception as exc:
        return f"<unreadable: {exc}>"


def signed32(value):
    if not -(1 << 31) <= value < (1 << 31):
        raise OverflowError(f"rel32 out of range: {value}")
    return struct.pack("<i", value)


def build_flag_helper(helper_address, a30_address, prop_address, names):
    """Return helper code that preserves RDX and returns the correct ZF."""
    code = bytearray()
    # push rdx; mov rdx,[rip+A30]; test rdx,rdx
    code += b"\x52"
    code += b"\x48\x8B\x15" + signed32(a30_address - (helper_address + len(code) + 7))
    code += b"\x48\x85\xD2"

    fixups = []
    labels = {}

    def mark(name):
        labels[name] = len(code)

    def jcc(opcode2, target_label):
        # 0F 84 = JE, 0F 85 = JNE, rel32 starts 2 bytes after opcode.
        code.extend((0x0F, opcode2, 0, 0, 0, 0))
        fixups.append((len(code) - 4, target_label))

    def jmp(target_label):
        code.append(0xE9)
        code.extend(b"\x00\x00\x00\x00")
        fixups.append((len(code) - 4, target_label))

    jcc(0x84, "fallback")  # A30 == NULL -> original shared-byte behavior.

    for idx, name in enumerate(names):
        next_label = f"next_{idx}"
        raw = name.encode("ascii") + b"\x00"
        for offset, value in enumerate(raw):
            if offset == 0:
                code += b"\x80\x3A" + bytes((value,))  # cmp byte ptr [rdx],imm8
            elif offset <= 0x7F:
                code += b"\x80\x7A" + bytes((offset, value))  # cmp [rdx+disp8],imm8
            else:
                code += b"\x80\xBA" + struct.pack("<i", offset) + bytes((value,))
            jcc(0x85, next_label)
        # Exact match including NUL: set ZF=1 as though Prop were zero.
        code += b"\x31\xD2"  # xor edx,edx
        jmp("done")
        mark(next_label)

    mark("fallback")
    # cmp byte ptr [rip+Prop],0 ; exactly reproduce original behavior for all
    # non-allowlisted provenance labels, including ForceTaint_Strong.
    cmp_start = helper_address + len(code)
    code += b"\x80\x3D" + signed32(prop_address - (cmp_start + 7)) + b"\x00"
    mark("done")
    code += b"\x5A\xC3"  # pop rdx; ret. Neither instruction changes flags.

    for operand_offset, label in fixups:
        target = helper_address + labels[label]
        after_disp = helper_address + operand_offset + 4
        code[operand_offset:operand_offset + 4] = signed32(target - after_disp)

    if len(code) >= PAGE_SIZE:
        raise RuntimeError(f"Helper too large for one page: {len(code)} bytes")
    return bytes(code)


def allocate_helper_near(handle, base, image_size, site_addresses):
    granularity = 0x10000
    image_end = base + image_size
    preferred = (image_end + granularity - 1) & ~(granularity - 1)
    # Try after the image first, then alternate around it. The helper must be
    # within rel32 reach of every call site and the two global byte addresses.
    max_radius = 0x70000000
    for radius in range(0, max_radius + 1, granularity):
        candidates = [preferred + radius]
        if radius:
            candidates.append(preferred - radius)
        for candidate in candidates:
            if candidate <= 0x10000 or candidate >= 0x00007FFF00000000:
                continue
            try:
                signed32((base + A30_RVA) - (candidate + 7))
                signed32((base + PROP_RVA) - (candidate + 7))
                for site in site_addresses:
                    signed32(candidate - (site + 5))
            except OverflowError:
                continue
            ptr = kernel32.VirtualAllocEx(
                handle, ctypes.c_void_p(candidate), PAGE_SIZE,
                MEM_RESERVE_COMMIT, PAGE_READWRITE
            )
            if ptr:
                return int(ptr)
    raise RuntimeError("Could not allocate helper page within rel32 reach of all 97 sites and globals")


def protect_helper_executable(handle, helper):
    old = wintypes.DWORD(0)
    if not kernel32.VirtualProtectEx(
        handle, ctypes.c_void_p(helper), PAGE_SIZE,
        PAGE_EXECUTE_READ, ctypes.byref(old)
    ):
        raise OSError(winerr("Could not mark helper page PAGE_EXECUTE_READ"))
    observed = int(query_mbi(handle, helper).Protect)
    if observed != PAGE_EXECUTE_READ:
        raise RuntimeError(
            f"Helper protection verify failed: expected=0x{PAGE_EXECUTE_READ:X} got=0x{observed:X}"
        )
    log(f"HELPER protection set PAGE_EXECUTE_READ; previous=0x{old.value:X}; verified")


def load_state():
    if not os.path.isfile(STATE_PATH):
        raise RuntimeError(f"No state file: {STATE_PATH}")
    with open(STATE_PATH, "r", encoding="utf-8") as f:
        state = json.load(f)
    if state.get("format") != 1:
        raise RuntimeError("Unknown propagation patch state format")
    return state


def save_state(state):
    tmp = STATE_PATH + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(state, f, indent=2, sort_keys=True)
        f.write("\n")
    os.replace(tmp, STATE_PATH)


def get_context():
    matches, pid = discover_process()
    base, image_size, image_path = find_main_module(pid)
    if image_size < MIN_IMAGE_SIZE:
        raise RuntimeError(
            f"Unexpected live image size 0x{image_size:X}; expected >=0x{MIN_IMAGE_SIZE:X}"
        )
    rights = PROCESS_QUERY_INFORMATION | PROCESS_VM_OPERATION | PROCESS_VM_READ | PROCESS_VM_WRITE
    handle = kernel32.OpenProcess(rights, False, pid)
    if not handle:
        raise OSError(winerr("OpenProcess failed; try an elevated CMD"))
    creation = FILETIME()
    exit_time = FILETIME()
    kernel_time = FILETIME()
    user_time = FILETIME()
    if not kernel32.GetProcessTimes(
        handle, ctypes.byref(creation), ctypes.byref(exit_time),
        ctypes.byref(kernel_time), ctypes.byref(user_time)
    ):
        kernel32.CloseHandle(handle)
        raise OSError(winerr("GetProcessTimes failed"))
    creation_value = (int(creation.dwHighDateTime) << 32) | int(creation.dwLowDateTime)
    return {
        "matches": matches, "pid": pid, "base": base,
        "image_size": image_size, "image_path": image_path,
        "creation_time": creation_value,
        "handle": handle,
    }


def expected_cmp_bytes(base, site_rva):
    site_addr = base + site_rva
    prop_addr = base + PROP_RVA
    disp = prop_addr - (site_addr + SITE_LENGTH)
    return b"\x80\x3D" + signed32(disp) + b"\x00"


def scan_live_sites(ctx):
    h = ctx["handle"]
    base = ctx["base"]
    data = read_exact(h, base + SCAN_START_RVA, SCAN_END_RVA - SCAN_START_RVA)
    found = []
    idx = 0
    while True:
        idx = data.find(b"\x80\x3D", idx)
        if idx < 0:
            break
        if idx + 9 <= len(data) and data[idx + 6] == 0:
            site_rva = SCAN_START_RVA + idx
            disp = struct.unpack_from("<i", data, idx + 2)[0]
            target = base + site_rva + 7 + disp
            if target == base + PROP_RVA:
                consumer = data[idx + 7:idx + 9]
                # Each captured instruction consumes only ZF from this CMP.
                valid = (
                    consumer in (b"\x74", b"\x75") or
                    consumer in (b"\x0F\x94", b"\x0F\x95", b"\x0F\x84", b"\x0F\x85")
                )
                # The short conditional branch opcode is one byte; accept it
                # based on the first byte, while two-byte forms are exact.
                if not valid and consumer[0] in (0x74, 0x75):
                    valid = True
                if not valid:
                    raise RuntimeError(
                        f"Unexpected flag consumer after site RVA 0x{site_rva:X}: {consumer.hex(' ')}"
                    )
                original = data[idx:idx + SITE_LENGTH]
                expected = expected_cmp_bytes(base, site_rva)
                if original != expected:
                    raise RuntimeError(
                        f"Unexpected CMP encoding at RVA 0x{site_rva:X}: "
                        f"{original.hex(' ')} expected {expected.hex(' ')}"
                    )
                found.append((site_rva, original, consumer))
        idx += 1
    found_rvas = tuple(x[0] for x in found)
    if found_rvas != tuple(sorted(EXPECTED_SITE_RVAS)):
        missing = sorted(set(EXPECTED_SITE_RVAS) - set(found_rvas))
        extra = sorted(set(found_rvas) - set(EXPECTED_SITE_RVAS))
        raise RuntimeError(
            f"Live Prop-site manifest mismatch: found={len(found)} expected={len(EXPECTED_SITE_RVAS)} "
            f"missing={[hex(x) for x in missing]} extra={[hex(x) for x in extra]}"
        )
    return found


def validate_context(ctx, require_original_sites=True):
    h = ctx["handle"]
    base = ctx["base"]
    log(f"Matching processes={ctx['matches']} selected PID={ctx['pid']}")
    log(
        f"Live module base=0x{base:016X} size=0x{ctx['image_size']:X} "
        f"delta={base - KNOWN_IMAGE_BASE:+#x} path={ctx['image_path']}"
    )
    p1 = read_exact(h, base + POLICY1_RVA, len(POLICY1_SIGNATURE))
    p2 = read_exact(h, base + POLICY2_RVA, len(POLICY2_PREFIX))
    p1patch = read_exact(h, base + POLICY1_PATCH_RVA, len(POLICY1_PATCH_ORIGINAL))
    p2patch = read_exact(h, base + POLICY2_PATCH_RVA, len(POLICY2_PATCH_ORIGINAL))
    log(f"Policy 1 signature={'MATCH' if p1 == POLICY1_SIGNATURE else 'MISMATCH'}")
    log(f"Policy 2 prefix={'MATCH' if p2 == POLICY2_PREFIX else 'MISMATCH'}")
    log(f"Policy 1 patch bytes={p1patch.hex(' ')}")
    log(f"Policy 2 patch bytes={p2patch.hex(' ')}")
    if p1 != POLICY1_SIGNATURE or p2 != POLICY2_PREFIX:
        raise RuntimeError("Policy function signature mismatch; wrong build or modified code")
    if p1patch != POLICY1_PATCH_ORIGINAL or p2patch != POLICY2_PATCH_ORIGINAL:
        raise RuntimeError(
            "Policy 1/2 are not original. Restart WoW to discard the previous dual-policy patch, "
            "then rerun this script."
        )

    prop = read_exact(h, base + PROP_RVA, 1)[0]
    source = read_exact(h, base + GLOBAL_PROP_SOURCE_RVA, 1)[0]
    a30_ptr = struct.unpack("<Q", read_exact(h, base + A30_RVA, 8))[0]
    a48_ptr = struct.unpack("<Q", read_exact(h, base + A48_RVA, 8))[0]
    log(f"Propagation byte RVA=0x{PROP_RVA:X} value=0x{prop:02X}")
    log(f"Legacy source byte RVA=0x{GLOBAL_PROP_SOURCE_RVA:X} value=0x{source:02X}")
    log(f"A30=0x{a30_ptr:016X} {read_cstring(h, a30_ptr)}")
    log(f"A48=0x{a48_ptr:016X} {read_cstring(h, a48_ptr)} (logged only; not used for authorization)")
    if prop != 1 or source != 1:
        raise RuntimeError(
            "Expected normal propagation bytes to both equal 1. Restart/restore the legacy global patch first."
        )

    sites = scan_live_sites(ctx)
    log(f"Live propagation CMP sites: {len(sites)} / expected {len(EXPECTED_SITE_RVAS)}")
    if require_original_sites:
        for site_rva, original, consumer in sites:
            if original != expected_cmp_bytes(base, site_rva):
                raise RuntimeError(f"Unexpected site code at RVA 0x{site_rva:X}")
    for site_rva, original, consumer in sites:
        address = base + site_rva
        mbi = query_mbi(h, address)
        if int(mbi.State) != MEM_COMMIT or int(mbi.Protect) & PAGE_GUARD:
            raise RuntimeError(f"Site page is not safely committed at RVA 0x{site_rva:X}")
        if (int(mbi.Protect) & 0xFF) not in EXECUTABLE_PROTECTIONS:
            raise RuntimeError(
                f"Site page not currently executable at RVA 0x{site_rva:X}: Protect=0x{int(mbi.Protect):X}"
            )
    log("All 97 site pages are committed and executable")
    return sites


def check_active_state(ctx, state):
    if not state.get("active", False) or state.get("pending", False):
        return False
    same_instance = (
        int(state.get("pid", -1)) == ctx["pid"] and
        int(state.get("image_base", -1)) == ctx["base"] and
        int(state.get("process_creation_time", -1)) == ctx["creation_time"]
    )
    if not same_instance:
        return False
    h = ctx["handle"]
    helper = int(state["helper"])
    helper_bytes = bytes.fromhex(state["helper_bytes"])
    if read_exact(h, helper, len(helper_bytes)) != helper_bytes:
        raise RuntimeError("State says patch is active, but helper code does not match")
    good = 0
    for item in state["sites"]:
        current = read_exact(h, int(item["address"]), 7)
        expected = bytes.fromhex(item["detour"])
        if current != expected:
            raise RuntimeError(
                f"Active patch site mismatch at RVA 0x{int(item['rva']):X}: {current.hex(' ')}"
            )
        good += 1
    log(f"ACTIVE PATCH VERIFIED: helper=0x{helper:016X}; sites={good}/97; PID creation identity matches")
    return True


def check_command(ctx):
    if os.path.isfile(STATE_PATH):
        try:
            state = load_state()
            if check_active_state(ctx, state):
                log("CHECK RESULT: current process already has the complete propagation patch")
                return
        except Exception as exc:
            log(f"Active-state check did not validate: {exc}")
            raise
    sites = validate_context(ctx)
    log("CHECK RESULT: exact 97-site propagation manifest matches; no target bytes changed")
    for rva, original, consumer in sites:
        log(f"SITE RVA=0x{rva:X} original={original.hex(' ')} consumer={consumer.hex(' ')}")


def build_detours(helper, base, sites):
    result = []
    for site_rva, original, consumer in sites:
        site = base + site_rva
        call = b"\xE8" + signed32(helper - (site + 5)) + b"\x90\x90"
        if len(call) != SITE_LENGTH:
            raise AssertionError("Incorrect detour length")
        result.append((site_rva, original, call, consumer))
    return result


def apply_command(ctx):
    h = ctx["handle"]
    base = ctx["base"]
    sites = validate_context(ctx)
    site_addresses = [base + x[0] for x in sites]
    helper = allocate_helper_near(h, base, ctx["image_size"], site_addresses)
    helper_bytes = b""
    patched = []
    state_written = False
    try:
        helper_bytes = build_flag_helper(
            helper, base + A30_RVA, base + PROP_RVA, USER_ADDON_ALLOWLIST
        )
        write_exact(h, helper, helper_bytes)
        protect_helper_executable(h, helper)
        if read_exact(h, helper, len(helper_bytes)) != helper_bytes:
            raise RuntimeError("Helper code read-back verification failed")
        if not kernel32.FlushInstructionCache(h, ctypes.c_void_p(helper), len(helper_bytes)):
            raise OSError(winerr("FlushInstructionCache(helper) failed"))
        log(f"Helper allocated at 0x{helper:016X}; size={len(helper_bytes)} bytes")

        detours = build_detours(helper, base, sites)
        state = {
            "format": 1,
            "active": True,
            "pending": True,
            "created": datetime.now().astimezone().isoformat(timespec="seconds"),
            "pid": ctx["pid"],
            "process_creation_time": ctx["creation_time"],
            "image_base": base,
            "image_size": ctx["image_size"],
            "helper": helper,
            "helper_size": len(helper_bytes),
            "helper_bytes": helper_bytes.hex(),
            "a30_address": base + A30_RVA,
            "prop_address": base + PROP_RVA,
            "allowlist": list(USER_ADDON_ALLOWLIST),
            "sites": [
                {"rva": rva, "address": base + rva,
                 "original": original.hex(), "detour": detour.hex(),
                 "consumer": consumer.hex()}
                for rva, original, detour, consumer in detours
            ],
        }
        save_state(state)
        state_written = True

        log("WARNING: patching 97 live code sites is not atomic; no threads are suspended")
        for rva, original, detour, consumer in detours:
            address = base + rva
            protected_write_range(
                h, address, detour, expected_before=original,
                label=f"propagation-site write RVA 0x{rva:X}"
            )
            patched.append((rva, original, detour))
        state["pending"] = False
        state["applied"] = datetime.now().astimezone().isoformat(timespec="seconds")
        save_state(state)
        log(f"SUCCESS: all {len(patched)} propagation sites redirected to scoped helper")
        log("Global propagation byte and Policy 1/Policy 2 code were not modified")
        log("A restart discards the 97 detours and helper allocation")
    except Exception as exc:
        log(f"APPLY ERROR: {exc}; inspecting all sites for complete or partial writes")
        rollback_errors = []
        # A failed WriteProcessMemory can theoretically leave a partial prefix.
        # Inspect every recorded site, not only writes whose helper returned.
        for rva, original, detour, consumer in reversed(locals().get("detours", [])):
            address = base + rva
            try:
                current = read_exact(h, address, len(original))
                if current == original:
                    continue
                partial_prefix = any(
                    current == detour[:n] + original[n:]
                    for n in range(1, len(original) + 1)
                )
                if current != detour and not partial_prefix:
                    raise RuntimeError(
                        f"unknown bytes during rollback: {current.hex(' ')}"
                    )
                protected_write_range(
                    h, address, original, expected_before=current,
                    label=f"rollback RVA 0x{rva:X}"
                )
            except Exception as rollback_exc:
                rollback_errors.append(f"RVA 0x{rva:X}: {rollback_exc}")
        if not rollback_errors:
            if not kernel32.VirtualFreeEx(h, ctypes.c_void_p(helper), 0, MEM_RELEASE):
                rollback_errors.append(f"helper free failed at 0x{helper:016X}: WinError {ctypes.get_last_error()}")
            else:
                log("Rollback completed; helper allocation freed")
        if rollback_errors:
            log("CRITICAL rollback errors: " + " | ".join(rollback_errors))
            log("Helper allocation retained because rollback/free did not fully complete")
        if state_written:
            try:
                state["active"] = bool(rollback_errors)
                state["pending"] = False
                state["rollback_errors"] = rollback_errors
                save_state(state)
            except Exception as save_exc:
                log(f"Could not update state after rollback: {save_exc}")
        raise


def restore_command(ctx):
    state = load_state()
    if not state.get("active", False) and not state.get("pending", False):
        log("State is already inactive; no target bytes changed")
        return
    if (
        int(state.get("pid", -1)) != ctx["pid"] or
        int(state.get("image_base", -1)) != ctx["base"] or
        int(state.get("process_creation_time", -1)) != ctx["creation_time"]
    ):
        log(
            "STATE BELONGS TO A DIFFERENT PROCESS INSTANCE. The old process has exited; "
            "its in-memory detours/helper were discarded by Windows. No current process bytes changed."
        )
        state["active"] = False
        state["pending"] = False
        state["stale"] = True
        save_state(state)
        return

    h = ctx["handle"]
    restored = 0
    for item in state.get("sites", []):
        address = int(item["address"])
        original = bytes.fromhex(item["original"])
        detour = bytes.fromhex(item["detour"])
        current = read_exact(h, address, len(original))
        if current == original:
            continue
        if current != detour:
            raise RuntimeError(
                f"Site RVA 0x{int(item['rva']):X} contains unexpected bytes: {current.hex(' ')}; "
                "refusing to overwrite unknown code"
            )
        protected_write_range(
            h, address, original, expected_before=detour,
            label=f"restore RVA 0x{int(item['rva']):X}"
        )
        restored += 1
    # Verify every site is back to its captured original before freeing helper.
    for item in state.get("sites", []):
        address = int(item["address"])
        original = bytes.fromhex(item["original"])
        if read_exact(h, address, len(original)) != original:
            raise RuntimeError(f"Restore verification failed at RVA 0x{int(item['rva']):X}")
    helper = int(state.get("helper", 0))
    if helper:
        if not kernel32.VirtualFreeEx(h, ctypes.c_void_p(helper), 0, MEM_RELEASE):
            raise OSError(winerr(f"Could not free helper at 0x{helper:016X}"))
        log(f"Helper allocation freed at 0x{helper:016X}")
    state["active"] = False
    state["pending"] = False
    state["restored"] = datetime.now().astimezone().isoformat(timespec="seconds")
    state["sites_restored_this_run"] = restored
    save_state(state)
    log(f"RESTORE SUCCESS: all {len(state.get('sites', []))} sites are original; changed={restored}")


def main():
    parser = argparse.ArgumentParser(description="Scoped live Firestorm AddOn secret-flag propagation experiment")
    parser.add_argument("action", choices=("check", "apply", "restore"))
    parser.add_argument("--yes", action="store_true", help="confirm the live-process code patch")
    args = parser.parse_args()
    log("FIRESTORM USER-ADDON SECRET-PROPAGATION PATCH")
    log(f"Time={datetime.now().astimezone().isoformat(timespec='seconds')} action={args.action}")
    log("Live process only; no executable image bytes are read from disk")
    log("Protected reads and code writes restore exact original page protections and verify them")
    log("No threads are suspended; helper execution is local to the live target process")
    log(f"Python={sys.version.split()[0]} bitness={struct.calcsize('P') * 8}")
    if struct.calcsize("P") != 8:
        raise RuntimeError("Use 64-bit Python")
    if args.action == "apply" and not args.yes:
        raise RuntimeError("Apply requires explicit --yes: py -3 firestorm_user_addon_secret_propagation_patch.py apply --yes")

    ctx = get_context()
    try:
        log(
            f"Attached PID={ctx['pid']} base=0x{ctx['base']:016X} "
            f"image_size=0x{ctx['image_size']:X} "
            f"process_creation_time={ctx['creation_time']}"
        )
        if args.action == "check":
            check_command(ctx)
        elif args.action == "apply":
            apply_command(ctx)
        elif args.action == "restore":
            restore_command(ctx)
        log(
            f"SUMMARY protected_reads={PROTECTED_READS} "
            f"read_protection_restores_verified={PROTECTED_READ_RESTORES} "
            f"code_write_protection_restores_verified={PROTECTED_WRITE_RESTORES}"
        )
    finally:
        kernel32.CloseHandle(ctx["handle"])


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        log(f"FATAL: {type(exc).__name__}: {exc}")
        log(traceback.format_exc())
        log(
            f"SUMMARY protected_reads={PROTECTED_READS} "
            f"read_protection_restores_verified={PROTECTED_READ_RESTORES} "
            f"code_write_protection_restores_verified={PROTECTED_WRITE_RESTORES}"
        )
        save_log()
        raise SystemExit(1)
    else:
        save_log()
