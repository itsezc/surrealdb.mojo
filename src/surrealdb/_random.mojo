from std.collections import List
from sys.ffi import external_call


def random_bytes(n: Int) -> List[UInt8]:
    """`n` bytes from the operating system's CSPRNG, via getentropy(2)
    (macOS, and glibc 2.25 or later)."""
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
