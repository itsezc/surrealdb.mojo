from std.collections import List
from sys.ffi import external_call
from sys.info import CompilationTarget


def random_bytes(n: Int) -> List[UInt8]:
    """`n` bytes from the operating system's CSPRNG: getentropy(2) on macOS,
    /dev/urandom on Linux (getentropy needs glibc 2.25, newer than the
    oldest glibc the pixi environment allows)."""
    @parameter
    if CompilationTarget.is_macos():
        var out = List[UInt8](length=n, fill=0)
        var done = 0
        while done < n:
            # getentropy fills at most 256 bytes per call.
            var chunk = min(n - done, 256)
            var rc = external_call["getentropy", Int32](out.unsafe_ptr() + done, chunk)
            if rc != 0:
                raise Error("getentropy failed; could not read " + String(n) + " random bytes")
            done += chunk
        return out^
    else:
        var out: List[UInt8]
        with open("/dev/urandom", "r") as f:
            out = f.read_bytes(n)
        if len(out) != n:
            raise Error("could not read " + String(n) + " random bytes")
        return out^
