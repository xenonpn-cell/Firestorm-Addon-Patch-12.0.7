
import ctypes
import csv
import os
import subprocess
from ctypes import wintypes
from datetime import datetime
from pathlib import Path


# ============================================================
# CONFIGURATION
# ============================================================

ADDRESS = 0x1435B5C63
EXE_NAME = "WoW 12.0.7 - Firestorm.exe"

# 500 KiB before and after the target address.
RADIUS = 500 * 1024

BYTES_PER_LINE = 16

# Windows memory constants
MEM_COMMIT = 0x1000

PAGE_NOACCESS = 0x01
PAGE_READONLY = 0x02
PAGE_READWRITE = 0x04
PAGE_WRITECOPY = 0x08
PAGE_EXECUTE = 0x10
PAGE_EXECUTE_READ = 0x20
PAGE_EXECUTE_READWRITE = 0x40
PAGE_EXECUTE_WRITECOPY = 0x80

PAGE_GUARD = 0x100

# Protections which already permit reading.
READABLE_PROTECTIONS = {
    PAGE_READONLY,
    PAGE_READWRITE,
    PAGE_WRITECOPY,
    PAGE_EXECUTE_READ,
    PAGE_EXECUTE_READWRITE,
    PAGE_EXECUTE_WRITECOPY,
}

# Only these protections will be temporarily changed.
TEMPORARILY_UNLOCKABLE = {
    PAGE_NOACCESS: PAGE_READONLY,
    PAGE_EXECUTE: PAGE_EXECUTE_READ,
}


# ============================================================
# STRUCTURES
# ============================================================

class SYSTEM_INFO(ctypes.Structure):
    _fields_ = [
        ("dwOemId", wintypes.DWORD),
        ("dwPageSize", wintypes.DWORD),
        ("lpMinimumApplicationAddress", ctypes.c_void_p),
        ("lpMaximumApplicationAddress", ctypes.c_void_p),
        ("dwActiveProcessorMask", ctypes.c_size_t),
        ("dwNumberOfProcessors", wintypes.DWORD),
        ("dwProcessorType", wintypes.DWORD),
        ("dwAllocationGranularity", wintypes.DWORD),
        ("wProcessorLevel", wintypes.WORD),
        ("wProcessorRevision", wintypes.WORD),
    ]


class MEMORY_BASIC_INFORMATION(ctypes.Structure):
    _fields_ = [
        ("BaseAddress", ctypes.c_void_p),
        ("AllocationBase", ctypes.c_void_p),
        ("AllocationProtect", wintypes.DWORD),
        ("PartitionId", wintypes.WORD),
        ("RegionSize", ctypes.c_size_t),
        ("State", wintypes.DWORD),
        ("Protect", wintypes.DWORD),
        ("Type", wintypes.DWORD),
    ]


# ============================================================
# WINDOWS API
# ============================================================

if os.name != "nt":
    raise RuntimeError("This script requires Windows.")

if ctypes.sizeof(ctypes.c_void_p) != 8:
    raise RuntimeError("Use 64-bit Python for the 64-bit Firestorm process.")

kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

kernel32.OpenProcess.restype = wintypes.HANDLE
kernel32.OpenProcess.argtypes = [
    wintypes.DWORD,
    wintypes.BOOL,
    wintypes.DWORD,
]

kernel32.ReadProcessMemory.restype = wintypes.BOOL
kernel32.ReadProcessMemory.argtypes = [
    wintypes.HANDLE,
    ctypes.c_void_p,
    ctypes.c_void_p,
    ctypes.c_size_t,
    ctypes.POINTER(ctypes.c_size_t),
]

kernel32.VirtualQueryEx.restype = ctypes.c_size_t
kernel32.VirtualQueryEx.argtypes = [
    wintypes.HANDLE,
    ctypes.c_void_p,
    ctypes.POINTER(MEMORY_BASIC_INFORMATION),
    ctypes.c_size_t,
]

kernel32.VirtualProtectEx.restype = wintypes.BOOL
kernel32.VirtualProtectEx.argtypes = [
    wintypes.HANDLE,
    ctypes.c_void_p,
    ctypes.c_size_t,
    wintypes.DWORD,
    ctypes.POINTER(wintypes.DWORD),
]

kernel32.GetSystemInfo.restype = None
kernel32.GetSystemInfo.argtypes = [
    ctypes.POINTER(SYSTEM_INFO),
]

kernel32.CloseHandle.restype = wintypes.BOOL
kernel32.CloseHandle.argtypes = [
    wintypes.HANDLE,
]


# PROCESS ACCESS
PROCESS_VM_OPERATION = 0x0008
PROCESS_VM_READ = 0x0010
PROCESS_QUERY_INFORMATION = 0x0400

PROCESS_ACCESS = (
    PROCESS_VM_OPERATION
    | PROCESS_VM_READ
    | PROCESS_QUERY_INFORMATION
)


# ============================================================
# PROCESS DISCOVERY
# ============================================================

def find_game_pid():
    result = subprocess.run(
        [
            "tasklist",
            "/FI", f"IMAGENAME eq {EXE_NAME}",
            "/FO", "CSV",
            "/NH",
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )

    for row in csv.reader(result.stdout.splitlines()):
        if (
            len(row) >= 2
            and row[0].casefold() == EXE_NAME.casefold()
        ):
            return int(row[1])

    raise RuntimeError(
        f"Could not find running process: {EXE_NAME}"
    )


# ============================================================
# DESKTOP LOCATION
# ============================================================

def get_desktop_directory():
    shell32 = ctypes.WinDLL("shell32", use_last_error=True)

    shell32.SHGetFolderPathW.restype = ctypes.c_long
    shell32.SHGetFolderPathW.argtypes = [
        wintypes.HWND,
        ctypes.c_int,
        wintypes.HANDLE,
        wintypes.DWORD,
        wintypes.LPWSTR,
    ]

    buffer = ctypes.create_unicode_buffer(32768)

    # CSIDL_DESKTOPDIRECTORY
    result = shell32.SHGetFolderPathW(
        None,
        0x0010,
        None,
        0,
        buffer,
    )

    if result == 0 and Path(buffer.value).is_dir():
        return Path(buffer.value)

    fallback = Path.home() / "Desktop"

    if fallback.is_dir():
        return fallback

    return Path.home()


# ============================================================
# MEMORY PROTECTION DESCRIPTION
# ============================================================

def protection_name(protection):
    base = protection & 0xFF

    names = {
        PAGE_NOACCESS: "PAGE_NOACCESS",
        PAGE_READONLY: "PAGE_READONLY",
        PAGE_READWRITE: "PAGE_READWRITE",
        PAGE_WRITECOPY: "PAGE_WRITECOPY",
        PAGE_EXECUTE: "PAGE_EXECUTE",
        PAGE_EXECUTE_READ: "PAGE_EXECUTE_READ",
        PAGE_EXECUTE_READWRITE: "PAGE_EXECUTE_READWRITE",
        PAGE_EXECUTE_WRITECOPY: "PAGE_EXECUTE_WRITECOPY",
    }

    name = names.get(base, "UNKNOWN")

    if protection & PAGE_GUARD:
        name += " | PAGE_GUARD"

    if protection & 0x200:
        name += " | PAGE_NOCACHE"

    if protection & 0x400:
        name += " | PAGE_WRITECOMBINE"

    return name


# ============================================================
# SAFE MEMORY READ
# ============================================================

def read_process_memory(handle, address, size):
    buffer = ctypes.create_string_buffer(size)
    bytes_read = ctypes.c_size_t(0)

    success = kernel32.ReadProcessMemory(
        handle,
        ctypes.c_void_p(address),
        buffer,
        size,
        ctypes.byref(bytes_read),
    )

    return (
        buffer.raw[:bytes_read.value],
        bytes_read.value,
        success,
        ctypes.get_last_error() if not success else 0,
    )


# ============================================================
# MEMORY SCANNER
# ============================================================

def scan_memory(handle, start, end, page_size):

    total_size = end - start

    data = bytearray(total_size)
    readable = bytearray(total_size)

    unreadable_regions = []
    protection_changes = []

    restore_failures = []

    target_page = ADDRESS & ~(page_size - 1)

    target_page_info = {
        "page": target_page,
        "queried": False,
        "original_protection": None,
        "temporary_protection": None,
        "restored_protection": None,
        "method": "Not scanned",
        "restore_ok": None,
        "error": None,
    }

    stopped_early = False

    # Visit every Windows memory page intersecting the range.
    page_start = start & ~(page_size - 1)

    while page_start < end:

        chunk_start = max(start, page_start)
        chunk_end = min(end, page_start + page_size)

        chunk_size = chunk_end - chunk_start

        def mark_unreadable(reason):
            unreadable_regions.append(
                (chunk_start, chunk_end, reason)
            )

        mbi = MEMORY_BASIC_INFORMATION()

        query_result = kernel32.VirtualQueryEx(
            handle,
            ctypes.c_void_p(page_start),
            ctypes.byref(mbi),
            ctypes.sizeof(mbi),
        )

        if not query_result:
            error = ctypes.get_last_error()

            mark_unreadable(
                f"VirtualQueryEx failed: error {error}"
            )

            if page_start == target_page:
                target_page_info["error"] = (
                    f"VirtualQueryEx error {error}"
                )

            page_start += page_size
            continue

        state = int(mbi.State)
        protection = int(mbi.Protect)

        # Remember the original target page information.
        if page_start == target_page:
            target_page_info["queried"] = True
            target_page_info["original_protection"] = protection

        if state != MEM_COMMIT:
            mark_unreadable(
                f"Memory is not committed (State=0x{state:X})"
            )

            if page_start == target_page:
                target_page_info["method"] = "Not committed"

            page_start += page_size
            continue

        base_protection = protection & 0xFF

        # NEVER remove PAGE_GUARD.
        # Doing so could change the game's guard-page behavior.
        if protection & PAGE_GUARD:
            mark_unreadable(
                "PAGE_GUARD present - intentionally skipped"
            )

            if page_start == target_page:
                target_page_info["method"] = "PAGE_GUARD skipped"

            page_start += page_size
            continue

        temporarily_unlocked = False
        temporary_protection = None
        original_protection = None

        # ----------------------------------------------------
        # Already readable memory
        # ----------------------------------------------------

        if base_protection in READABLE_PROTECTIONS:

            if page_start == target_page:
                target_page_info["method"] = (
                    "Already readable - no protection change"
                )

        # ----------------------------------------------------
        # Protected memory
        # ----------------------------------------------------

        elif base_protection in TEMPORARILY_UNLOCKABLE:

            temporary_protection = (
                TEMPORARILY_UNLOCKABLE[base_protection]
            )

            original_protection = wintypes.DWORD()

            print(
                f"[UNLOCK] 0x{page_start:016X} "
                f"{protection_name(protection)}"
                f" -> {protection_name(temporary_protection)}"
            )

            changed = kernel32.VirtualProtectEx(
                handle,
                ctypes.c_void_p(page_start),
                page_size,
                temporary_protection,
                ctypes.byref(original_protection),
            )

            if not changed:
                error = ctypes.get_last_error()

                mark_unreadable(
                    f"VirtualProtectEx failed: error {error}"
                )

                if page_start == target_page:
                    target_page_info["method"] = (
                        "Temporary unlock failed"
                    )
                    target_page_info["error"] = (
                        f"VirtualProtectEx error {error}"
                    )

                page_start += page_size
                continue

            temporarily_unlocked = True

            if page_start == target_page:
                target_page_info["temporary_protection"] = (
                    temporary_protection
                )
                target_page_info["method"] = (
                    "Temporarily unlocked for reading"
                )

        else:

            mark_unreadable(
                f"Unsupported protection: "
                f"{protection_name(protection)}"
            )

            if page_start == target_page:
                target_page_info["method"] = (
                    "Unsupported protection"
                )

            page_start += page_size
            continue

        # ----------------------------------------------------
        # Read page
        # ----------------------------------------------------

        try:

            chunk, bytes_read, success, error = (
                read_process_memory(
                    handle,
                    chunk_start,
                    chunk_size,
                )
            )

            if bytes_read:
                destination = chunk_start - start

                data[
                    destination:destination + bytes_read
                ] = chunk

                readable[
                    destination:destination + bytes_read
                ] = b"\x01" * bytes_read

            if bytes_read < chunk_size:
                missing_start = chunk_start + bytes_read

                unreadable_regions.append(
                    (
                        missing_start,
                        chunk_end,
                        (
                            "ReadProcessMemory incomplete: "
                            f"error {error}"
                        ),
                    )
                )

        finally:

            # ------------------------------------------------
            # IMMEDIATELY RESTORE ORIGINAL PAGE PROTECTION
            # ------------------------------------------------

            if temporarily_unlocked:

                restored_old_protection = wintypes.DWORD()

                original_value = original_protection.value

                restored = kernel32.VirtualProtectEx(
                    handle,
                    ctypes.c_void_p(page_start),
                    page_size,
                    original_value,
                    ctypes.byref(restored_old_protection),
                )

                if restored:

                    print(
                        f"[LOCK]   0x{page_start:016X} "
                        f"restored to "
                        f"{protection_name(original_value)}"
                    )

                    event = {
                        "page": page_start,
                        "queried_protection": protection,
                        "original_protection": original_value,
                        "temporary_protection": temporary_protection,
                        "restore_ok": True,
                        "restore_error": None,
                    }

                    if page_start == target_page:
                        target_page_info["restored_protection"] = (
                            original_value
                        )
                        target_page_info["restore_ok"] = True

                else:

                    error = ctypes.get_last_error()

                    print(
                        f"[CRITICAL] FAILED TO RESTORE "
                        f"PAGE 0x{page_start:016X}! "
                        f"Windows error {error}"
                    )

                    event = {
                        "page": page_start,
                        "queried_protection": protection,
                        "original_protection": original_value,
                        "temporary_protection": temporary_protection,
                        "restore_ok": False,
                        "restore_error": error,
                    }

                    restore_failures.append(event)

                    if page_start == target_page:
                        target_page_info["restore_ok"] = False
                        target_page_info["error"] = (
                            f"Restoration failed: error {error}"
                        )

                protection_changes.append(event)

                if not restored:
                    # Stop immediately rather than changing
                    # additional pages when restoration fails.
                    stopped_early = True

        if stopped_early:
            break

        page_start += page_size

    return {
        "data": data,
        "readable": readable,
        "unreadable_regions": unreadable_regions,
        "protection_changes": protection_changes,
        "restore_failures": restore_failures,
        "target_page_info": target_page_info,
        "stopped_early": stopped_early,
    }


# ============================================================
# TEXT DUMP GENERATOR
# ============================================================

def create_text_dump(
    output_path,
    pid,
    start,
    end,
    result,
    page_size,
):

    data = result["data"]
    readable = result["readable"]

    unreadable_regions = result["unreadable_regions"]
    protection_changes = result["protection_changes"]
    restore_failures = result["restore_failures"]
    target_page_info = result["target_page_info"]

    total_size = end - start

    target_offset = ADDRESS - start

    target_readable = readable[target_offset]

    lines = []

    def add(value=""):
        lines.append(str(value))

    # --------------------------------------------------------
    # HEADER
    # --------------------------------------------------------

    add("=" * 110)
    add("FIRESTORM 12.0.7 - PROCESS MEMORY DUMP")
    add("=" * 110)

    add(f"Process:              {EXE_NAME}")
    add(f"PID:                  {pid}")
    add(f"Capture time:         {datetime.now().isoformat(sep=' ')}")

    add()

    add(f"Target address:       0x{ADDRESS:016X}")
    add(f"Capture start:        0x{start:016X}")
    add(f"Capture end:          0x{end - 1:016X}")
    add(f"Bytes before target:  {RADIUS:,}")
    add(f"Bytes after target:   {RADIUS:,}")
    add(f"Total requested:      {total_size:,}")
    add(f"Page size:            {page_size:,}")

    add()
    add("=" * 110)
    add("IMPORTANT: EXACT BYTE MODIFIED BY fix_addons.py")
    add("=" * 110)

    add()
    add("                 >>>>>>>>>>> TARGET BYTE <<<<<<<<<<<")

    add(f"Absolute address:    0x{ADDRESS:016X}")
    add(f"Offset from start:   0x{target_offset:X}")
    add(f"Offset decimal:      {target_offset:,}")
    add(f"Page address:        0x{target_page_info['page']:016X}")

    if target_readable:
        target_value = data[target_offset]

        add(f"Current value:       0x{target_value:02X}")
        add(f"Decimal value:       {target_value}")

        if 0x20 <= target_value <= 0x7E:
            add(f"ASCII character:    {repr(chr(target_value))}")
        else:
            add("ASCII character:    Non-printable")
    else:
        add("Current value:       UNREADABLE")

    add()
    add("The byte marked [XX] in the dump is the exact byte")
    add("addressed by fix_addons.py:")
    add(f"0x{ADDRESS:016X}")
    add()
    add("The replacement value depends on the argument passed")
    add("to fix_addons.py (0 or 1).")
    add()

    # --------------------------------------------------------
    # TARGET PAGE PROTECTION
    # --------------------------------------------------------

    add("=" * 110)
    add("TARGET MEMORY PAGE PROTECTION")
    add("=" * 110)

    info = target_page_info

    add(f"Queried:             {info['queried']}")

    if info["original_protection"] is not None:
        add(
            "Original protection: "
            + protection_name(info["original_protection"])
            + f" (0x{info['original_protection']:X})"
        )

    if info["temporary_protection"] is not None:
        add(
            "Temporary protection: "
            + protection_name(info["temporary_protection"])
            + f" (0x{info['temporary_protection']:X})"
        )

    if info["restored_protection"] is not None:
        add(
            "Restored protection:  "
            + protection_name(info["restored_protection"])
            + f" (0x{info['restored_protection']:X})"
        )

    add(f"Read method:         {info['method']}")
    add(f"Restoration success: {info['restore_ok']}")

    if info["error"]:
        add(f"Error:               {info['error']}")

    add()

    # --------------------------------------------------------
    # DUMP EXPLANATION
    # --------------------------------------------------------

    add("=" * 110)
    add("MEMORY DUMP")
    add("=" * 110)

    add("Address = Absolute virtual address")
    add("Hex     = Exact bytes in hexadecimal")
    add("ASCII   = Printable ASCII; other values displayed as dots")
    add("[XX]    = Exact target byte modified by fix_addons.py")
    add("??      = Unreadable byte")
    add()
    add("The pointer underneath the target row identifies the")
    add("exact byte position within the hexadecimal column.")
    add()
    add("=" * 110)

    # --------------------------------------------------------
    # HEX + ASCII DATA
    # --------------------------------------------------------

    for line_offset in range(0, total_size, BYTES_PER_LINE):

        count = min(
            BYTES_PER_LINE,
            total_size - line_offset,
        )

        hex_tokens = []
        ascii_chars = []

        target_column = None

        for column in range(count):

            index = line_offset + column
            absolute_address = start + index

            if readable[index]:
                value = data[index]

                token = f"{value:02X}"

                if 0x20 <= value <= 0x7E:
                    ascii_chars.append(chr(value))
                else:
                    ascii_chars.append(".")

            else:
                token = "??"
                ascii_chars.append("?")

            if absolute_address == ADDRESS:
                target_column = column
                token = f"[{token}]"

            hex_tokens.append(token)

        address_text = f"{start + line_offset:016X}"

        hex_text = " ".join(hex_tokens)

        ascii_text = "".join(ascii_chars)

        if target_column is not None:

            add()
            add("!" * 110)
            add(
                f">>> TARGET BYTE FOUND AT "
                f"0x{ADDRESS:016X} <<<"
            )
            add("!" * 110)

            add(
                f"{address_text}  {hex_text}  |{ascii_text}|"
            )

            # Pointer to the exact target byte.
            pointer_position = (
                18 + target_column * 3
            )

            add(
                " " * pointer_position
                + "^^^^"
                + " EXACT BYTE MODIFIED BY fix_addons.py"
            )

            add("!" * 110)
            add()

        else:

            add(
                f"{address_text}  {hex_text}  |{ascii_text}|"
            )

    # --------------------------------------------------------
    # PROTECTION CHANGE LOG
    # --------------------------------------------------------

    add()
    add("=" * 110)
    add("TEMPORARY MEMORY PROTECTION CHANGES")
    add("=" * 110)

    add(
        "Pages are unlocked only for reading and then restored "
        "to their original protection."
    )

    add(
        "No memory bytes are written by this scanner."
    )

    if not protection_changes:
        add("No temporary protection changes were necessary.")

    for event in protection_changes:

        add()
        add(f"Page: 0x{event['page']:016X}")

        add(
            "Original: "
            + protection_name(event["original_protection"])
        )

        add(
            "Temporary: "
            + protection_name(event["temporary_protection"])
        )

        add(
            "Restored: "
            + (
                "YES"
                if event["restore_ok"]
                else "NO"
            )
        )

        if event["restore_error"] is not None:
            add(f"Windows error: {event['restore_error']}")

    # --------------------------------------------------------
    # UNREADABLE REGIONS
    # --------------------------------------------------------

    add()
    add("=" * 110)
    add("UNREADABLE MEMORY REGIONS")
    add("=" * 110)

    if not unreadable_regions:
        add("No unreadable regions encountered.")
    else:
        for gap_start, gap_end, reason in unreadable_regions:
            add(
                f"0x{gap_start:016X} - "
                f"0x{gap_end - 1:016X}"
            )
            add(f"Reason: {reason}")
            add()

    # --------------------------------------------------------
    # SUMMARY
    # --------------------------------------------------------

    readable_count = sum(readable)
    unreadable_count = total_size - readable_count

    add()
    add("=" * 110)
    add("SCAN SUMMARY")
    add("=" * 110)

    add(f"Requested bytes:        {total_size:,}")
    add(f"Successfully read:      {readable_count:,}")
    add(f"Unreadable bytes:       {unreadable_count:,}")

    add(
        f"Protection changes:     {len(protection_changes)}"
    )

    add(
        f"Restore failures:       {len(restore_failures)}"
    )

    add(
        f"Unreadable regions:     {len(unreadable_regions)}"
    )

    add(
        f"Target byte readable:   {target_readable}"
    )

    add(
        f"Scan stopped early:     {result['stopped_early']}"
    )

    if restore_failures:

        add()
        add("!!! CRITICAL: SOME PAGE PROTECTIONS WERE NOT RESTORED !!!")

        add(
            "Inspect the affected pages and restore their "
            "protection before continuing."
        )

    add()
    add("=" * 110)
    add("END OF MEMORY DUMP")
    add("=" * 110)

    output_path.write_text(
        "\n".join(lines),
        encoding="utf-8",
    )


# ============================================================
# MAIN
# ============================================================

def main():

    print("=" * 70)
    print("FIRESTORM MEMORY DUMP")
    print("=" * 70)

    print("[1] Finding Firestorm process...")

    pid = find_game_pid()

    print(f"Found PID: {pid}")

    start = ADDRESS - RADIUS

    # Include target byte and all 500 KiB after it.
    end = ADDRESS + RADIUS + 1

    print()
    print(f"Target:  0x{ADDRESS:016X}")
    print(f"Start:   0x{start:016X}")
    print(f"End:     0x{end - 1:016X}")
    print(f"Size:    {end - start:,} bytes")

    handle = kernel32.OpenProcess(
        PROCESS_ACCESS,
        False,
        pid,
    )

    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())

    try:

        system_info = SYSTEM_INFO()

        kernel32.GetSystemInfo(
            ctypes.byref(system_info)
        )

        page_size = int(system_info.dwPageSize)

        if page_size <= 0:
            raise RuntimeError("Could not determine Windows page size.")

        print()
        print("[2] Scanning process memory...")
        print("[3] Temporarily unlocking supported protected pages...")
        print("[4] Restoring original page protections...")
        print("[5] Generating hexadecimal and ASCII dump...")

        result = scan_memory(
            handle,
            start,
            end,
            page_size,
        )

    finally:

        kernel32.CloseHandle(handle)

    desktop = get_desktop_directory()

    timestamp = datetime.now().strftime(
        "%Y%m%d_%H%M%S"
    )

    output_path = desktop / (
        f"Firestorm_Memory_Dump_{timestamp}.txt"
    )

    create_text_dump(
        output_path,
        pid,
        start,
        end,
        result,
        page_size,
    )

    print()
    print("=" * 70)
    print("SCAN FINISHED")
    print("=" * 70)

    print(f"Output: {output_path}")

    target_offset = ADDRESS - start

    if result["readable"][target_offset]:

        value = result["data"][target_offset]

        print(
            f"Target byte: 0x{value:02X} ({value})"
        )

    else:

        print("WARNING: Target byte could not be read.")

    print(
        f"Readable bytes: "
        f"{sum(result['readable']):,} / "
        f"{len(result['readable']):,}"
    )

    print(
        f"Temporary protection changes: "
        f"{len(result['protection_changes'])}"
    )

    print(
        f"Protection restoration failures: "
        f"{len(result['restore_failures'])}"
    )

    if result["restore_failures"]:
        print()
        print("WARNING: Check the text report for restoration failures.")

    print("=" * 70)


if __name__ == "__main__":
    main()
