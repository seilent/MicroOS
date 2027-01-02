import os
import stat
import struct

SHARED = (255, 256)
MODEL = tuple(range(257, 280))
PERFORMANCE = 23
HALF = 49
WHOLE = 98
SHADERS = frozenset(n + k for k in (HALF, WHOLE) for n in (*SHARED, *MODEL, *(m + PERFORMANCE for m in MODEL)))
SPIRV = b"\x03\x02\x23\x07"
RCDATA = 10
VERSION = 16
ENTRIES = 4096
DIRECTORY = 1 << 31
TREE = 1 << 18
FIXED_INFO = b"\xbd\x04\xef\xfe"
INFO_LIMIT = 4096


class Error(ValueError):
    pass


class Dll:
    def __init__(self, fd, size, deadline):
        self.fd = fd
        self.size = size
        self.deadline = deadline
        self.tree = 0, b""
        self.sections()
        self.tree = self.base, os.pread(fd, TREE, self.base)

    def read(self, offset, length):
        vdf.check(self.deadline)
        if offset + length > self.size:
            raise Error("truncated")
        start, tree = self.tree
        if start <= offset and offset + length <= start + len(tree):
            return tree[offset - start:offset - start + length]
        data = os.pread(self.fd, length, offset)
        if len(data) != length:
            raise Error("truncated")
        return data

    def unpack(self, form, offset):
        return struct.unpack(form, self.read(offset, struct.calcsize(form)))

    def sections(self):
        if self.read(0, 2) != b"MZ":
            raise Error("no MZ header")
        pe, = self.unpack("<I", 60)
        if self.read(pe, 4) != b"PE\0\0":
            raise Error("no PE header")
        count, = self.unpack("<H", pe + 6)
        optional, = self.unpack("<H", pe + 20)
        if self.unpack("<H", pe + 24) != (0x20B,):
            raise Error("not PE32+")
        self.rva, self.length = self.unpack("<II", pe + 152)
        table = self.read(pe + 24 + optional, count * 40)
        for i in range(count):
            vsize, address, _, offset = struct.unpack_from("<IIII", table, i * 40 + 8)
            if address <= self.rva < address + vsize:
                self.base = self.rva - address + offset
                return
        raise Error("no resource section")

    def entries(self, offset):
        names, ids = self.unpack("<HH", self.base + offset + 12)
        if names + ids > ENTRIES:
            raise Error(f"{names + ids} resource entries")
        data = self.read(self.base + offset + 16, (names + ids) * 8)
        return dict(struct.iter_unpack("<II", data))

    def below(self, offset):
        if not offset & DIRECTORY:
            raise Error("a resource entry is no directory")
        return self.entries(offset & ~DIRECTORY)

    def blob(self, offset):
        leaf = next(iter(self.below(offset).values()), DIRECTORY)
        if leaf & DIRECTORY:
            raise Error("a resource has no data")
        address, size = self.unpack("<II", self.base + leaf)
        offset = address - self.rva + self.base
        if not self.rva <= address <= self.rva + self.length or offset + size > self.size:
            raise Error("a resource is outside its section")
        return offset, size


def version(dll, types):
    if VERSION not in types:
        return None
    for entry in dll.below(types[VERSION]).values():
        offset, size = dll.blob(entry)
        data = dll.read(offset, min(size, INFO_LIMIT))
        at = data.find(FIXED_INFO)
        if 0 <= at <= len(data) - 16:
            high, low = struct.unpack_from("<II", data, at + 8)
            return f"{high >> 16}.{high & 0xFFFF}.{low >> 16}.{low & 0xFFFF}"
    return None


def shaders(dll, types):
    if RCDATA not in types:
        return False
    found = dll.below(types[RCDATA])
    if not SHADERS <= found.keys():
        return False
    blobs = {n: dll.blob(entry) for n, entry in found.items()}
    return all(size >= 20 and size % 4 == 0 and dll.read(offset, 4) == SPIRV
               for offset, size in (blobs[n] for n in SHADERS))


def inspect(path, deadline=None):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise Error("not a regular file")
        dll = Dll(fd, st.st_size, deadline)
        types = dll.entries(0)
        try:
            release = version(dll, types)
        except Error:
            release = None
        return shaders(dll, types), release
    finally:
        os.close(fd)
