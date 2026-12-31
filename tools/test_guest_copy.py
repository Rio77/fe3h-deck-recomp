"""Exercise the production copy cache with a tiny fake transient allocator."""
from pathlib import Path
import subprocess
import tempfile

src = Path("runtime/nvn/vulkan/exec.c").read_text()
cache = src[src.index("#define GCOPY_TAB"):src.index("\n}", src.index("static VkSpan guest_copy("))+2]
start = src.index("static uint64_t hash_words(uint64_t h, const void *p, size_t n) {")
hash_fn = src[start:src.index("\n}", start)+2].replace("{", "{ hashes++;", 1)
code = r"""
#include <stdbool.h>
#include <stdint.h>
#include <assert.h>
#include <string.h>
typedef struct { void *ptr; } VkSpan;
static int hashes, copies;
static uint64_t seq = 1;
static uint64_t vk_pending_seq(void) { return seq; }
static unsigned char space[16][64];
static VkSpan vk_transient(size_t size, int align) {
    assert(size <= 64 && align == 256 && copies < 16);
    return (VkSpan){space[copies++]};
}
static VkSpan vk_transient_copy(const void *src, size_t len, int align) {
    VkSpan dst = vk_transient(len, align);
    memcpy(dst.ptr, src, len);
    return dst;
}
""" + hash_fn + chr(10) + cache + r"""
int main(void) {
    unsigned char data[64] = {1};
    uintptr_t p = (uintptr_t)data;
    void *first = guest_copy(p, 17).ptr;
    assert(hashes == 2 && copies == 1);
    assert(guest_copy(p, 17).ptr == first && hashes == 2);
    guest_copy_flush();
    assert(guest_copy(p, 17).ptr == first && hashes == 4);
    data[16] = 7;
    guest_copy_flush();
    unsigned char *updated = guest_copy(p, 17).ptr;
    assert(updated != first && updated[16] == 7 && copies == 2);
    seq++;
    assert(guest_copy(p, 17).ptr != updated && copies == 3);
    guest_copy_hard_reset();
    guest_copy(p, 17);
    guest_copy(p, 16);
    guest_copy(p+1, 16);
    assert(copies == 6);
    assert(!memcmp(guest_copy(0, 0).ptr, (char[16]){0}, 16));
}
"""
with tempfile.TemporaryDirectory() as temp:
    exe = Path(temp) / "guest-copy"
    subprocess.run(["clang", "-std=c11", "-O2", "-x", "c", "-", "-o", exe],
                   input=code, text=True, check=True)
    subprocess.run([exe], check=True)
print("PASS guest copy reuse, validation and invalidation")
