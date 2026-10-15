from std.collections import List


def random_bytes(n: Int) -> List[UInt8]:
    """`n` bytes from the operating system's CSPRNG (/dev/urandom)."""
    var out: List[UInt8]
    with open("/dev/urandom", "r") as f:
        out = f.read_bytes(n)
    if len(out) != n:
        raise Error("could not read " + String(n) + " random bytes")
    return out^
