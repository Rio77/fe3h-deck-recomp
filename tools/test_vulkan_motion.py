"""Compile the production predicates against minimal fixtures, without a GPU."""
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

root = Path("runtime/nvn/vulkan")
def function(file, name):
    text = (root / file).read_text()
    start = text.index(name)
    return text[start:text.index("\n}", start)+2] + "\n"

src = """
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#define VK_IMAGE_ASPECT_COLOR_BIT 1
#define VK_IMAGE_VIEW_TYPE_2D 2
typedef struct {
    unsigned width, height, levels, layers, depth, samples, aspect, base_type, astc_bw;
    bool scalable;
    void *pending_rgba;
} TexBackend;
"""
src += function("textures.c", "static bool replaces_image(")
src += function("exec.c", "static uint64_t hmix(")
src += function("exec.c", "static uint64_t fragment_fingerprint(")
src += """
int main(void) {
    int32_t r[] = {0,0,0,32,64,1};
    TexBackend b = {32,64,1,1,1,1,1,2};
    assert(replaces_image(&b,r));
    assert(!replaces_image(&b,NULL));
    for (int i=0;i<6;++i) {
        ++r[i]; assert(!replaces_image(&b,r)); --r[i];
    }
    #define CHECK(field,value) do { TexBackend x=b; x.field=value; assert(!replaces_image(&x,r)); } while(0)
    CHECK(samples,4); CHECK(depth,2); CHECK(levels,2); CHECK(layers,2);
    CHECK(scalable,true); CHECK(astc_bw,4); CHECK(pending_rgba,r);
    CHECK(base_type,3); CHECK(aspect,2);
    unsigned char code[2][560] = {{0}};
    for (int i=0;i<1024;i++) {
        unsigned char *p=code[i%2];
        p[48+(i/2)] ^= (i%2)+1;
        uint64_t want=hmix(1469598103934665603ull,p+48,512);
        assert(fragment_fingerprint((uintptr_t)p)==want);
        assert(fragment_fingerprint((uintptr_t)p)==want);
    }
}
"""
with TemporaryDirectory() as tmp:
    exe = Path(tmp) / "motion"
    run(["clang", "-std=c11", "-O2", "-x", "c", "-", "-o", exe], input=src, text=True, check=True)
    run([exe],check=True)
print("PASS Vulkan copy coverage and fragment fingerprint reuse")
