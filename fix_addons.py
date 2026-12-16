import ctypes
import sys
import subprocess
from ctypes import wintypes

ADDRESS = 0x1435B5C63
EXE_NAME = "WoW 12.0.7 - Firestorm.exe"

if len(sys.argv) != 2 or sys.argv[1] not in ("0", "1"):
    print("Usage: python virtual.py 0")
    print("       python virtual.py 1")
    raise SystemExit(1)

new_value = int(sys.argv[1])

# Find the current game PID.
result = subprocess.run(
    ["tasklist", "/FI", f"IMAGENAME eq {EXE_NAME}", "/FO", "CSV", "/NH"],
    capture_output=True,
    text=True
)

pid = None

for line in result.stdout.splitlines():
    parts = line.strip('"').split('","')
    if len(parts) >= 2 and parts[0].lower() == EXE_NAME.lower():
        pid = int(parts[1])
        break

if pid is None:
    raise RuntimeError("Could not find the running Firestorm process.")

print("Found game PID:", pid)

kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

kernel32.OpenProcess.restype = wintypes.HANDLE
kernel32.OpenProcess.argtypes = [
    wintypes.DWORD, wintypes.BOOL, wintypes.DWORD
]

kernel32.ReadProcessMemory.restype = wintypes.BOOL
kernel32.ReadProcessMemory.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p, ctypes.c_void_p,
    ctypes.c_size_t, ctypes.POINTER(ctypes.c_size_t)
]

kernel32.WriteProcessMemory.restype = wintypes.BOOL
kernel32.WriteProcessMemory.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p, ctypes.c_void_p,
    ctypes.c_size_t, ctypes.POINTER(ctypes.c_size_t)
]

kernel32.VirtualProtectEx.restype = wintypes.BOOL
kernel32.VirtualProtectEx.argtypes = [
    wintypes.HANDLE, ctypes.c_void_p, ctypes.c_size_t,
    wintypes.DWORD, ctypes.POINTER(wintypes.DWORD)
]

kernel32.CloseHandle.argtypes = [wintypes.HANDLE]

PROCESS_VM_OPERATION = 0x0008
PROCESS_VM_READ = 0x0010
PROCESS_VM_WRITE = 0x0020

h = kernel32.OpenProcess(
    PROCESS_VM_OPERATION | PROCESS_VM_READ | PROCESS_VM_WRITE,
    False,
    pid
)

if not h:
    raise ctypes.WinError(ctypes.get_last_error())

try:
    address = ctypes.c_void_p(ADDRESS)
    current = ctypes.c_ubyte()
    count = ctypes.c_size_t()

    if not kernel32.ReadProcessMemory(
        h, address, ctypes.byref(current), 1, ctypes.byref(count)
    ):
        raise ctypes.WinError(ctypes.get_last_error())

    print("Current byte:", current.value)

    old_protection = wintypes.DWORD()

    if not kernel32.VirtualProtectEx(
        h, address, 1, 0x04, ctypes.byref(old_protection)
    ):
        raise ctypes.WinError(ctypes.get_last_error())

    try:
        replacement = ctypes.c_ubyte(new_value)
        written = ctypes.c_size_t()

        if not kernel32.WriteProcessMemory(
            h, address, ctypes.byref(replacement), 1,
            ctypes.byref(written)
        ):
            raise ctypes.WinError(ctypes.get_last_error())

        if written.value != 1:
            raise RuntimeError("Failed to write exactly one byte.")

    finally:
        ignored = wintypes.DWORD()
        kernel32.VirtualProtectEx(
            h, address, 1, old_protection.value, ctypes.byref(ignored)
        )

    verify = ctypes.c_ubyte()
    count = ctypes.c_size_t()

    if not kernel32.ReadProcessMemory(
        h, address, ctypes.byref(verify), 1, ctypes.byref(count)
    ):
        raise ctypes.WinError(ctypes.get_last_error())

    print("New byte:", verify.value)

finally:
    kernel32.CloseHandle(h)