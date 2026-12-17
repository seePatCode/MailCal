#!/usr/bin/env python3
"""Read aggregate macOS counters for one running MailCal, including WebKit."""
import argparse
import ctypes as c
import statistics
import subprocess
import sys
import time


def observe(pid):
    # Test-only, private XNU ABI. See proc_info_private.h and mach/coalition.h.
    # Use a padded output buffer and reject incompatible layouts.
    lib = c.CDLL(None, use_errno=True)
    group = (c.c_uint64 * 5)()
    scale = (c.c_uint32 * 2)()
    if lib.mach_timebase_info(scale) or not all(scale):
        raise RuntimeError("Mach clock unavailable")
    if lib.proc_pidinfo(pid, 20, 0, group, c.sizeof(group)) != c.sizeof(group) or group[0] <= 1:
        raise RuntimeError("Cannot identify the app's resource coalition")
    read = lib.coalition_info_resource_usage
    read.argtypes = [c.c_uint64, c.c_void_p, c.c_size_t]

    def sample():
        values = (c.c_uint64 * 80)()
        if read(group[0], values, c.sizeof(values)) or values[23] != 7:
            raise RuntimeError("Unsupported or inaccessible coalition counters")
        if not values[40] or values[0] <= values[1]:
            raise RuntimeError("App exited or footprint unavailable")
        return (time.monotonic(), values[40] / 2**20,
                values[3] * scale[0] / scale[1] / 1e9, values[4], values[11] / 1e9)

    return sample


def measure(seconds):
    if sys.platform != "darwin":
        raise RuntimeError("Requires macOS")
    pids = subprocess.run(["pgrep", "-x", "MailCal"], stdout=subprocess.PIPE, text=True).stdout.split()
    if len(pids) != 1:
        raise RuntimeError("Start exactly one MailCal before measuring")
    sample = observe(int(pids[0]))
    start = sample()
    memory = [start[1]]
    print("Sampling MailCal and helpers for %d seconds" % seconds, flush=True)
    for offset in range(1, seconds + 1):
        time.sleep(max(0, start[0] + offset - time.monotonic()))
        end = sample()
        if end[0] - start[0] - offset > 2:
            raise RuntimeError("Sampling interrupted")
        memory.append(end[1])
    elapsed = end[0] - start[0]
    cpu, wakes, energy = [(b - a) / elapsed for a, b in zip(start[2:], end[2:])]
    if min(cpu, wakes, energy) < 0:
        raise RuntimeError("Counters reset during measurement")
    print("Physical footprint (MiB)   median %.1f   peak %.1f   final %.1f"
          % (statistics.median(memory), max(memory), memory[-1]))
    print("CPU (one core = 100%%)     %.2f%%" % (cpu * 100))
    print("Interrupt wakeups/s       %.1f" % wakes)
    print("Energy counter (mean)    ", "%.1f mW" % (energy * 1000) if energy else "unavailable")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("seconds", nargs="?", type=int, default=120)
    args = parser.parse_args()
    if args.seconds < 1:
        parser.error("duration must be positive")
    try:
        measure(args.seconds)
    except (AttributeError, OSError, RuntimeError) as error:
        sys.exit(str(error))
