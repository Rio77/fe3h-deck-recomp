"""vk_async_drain must not wait for the worker while the caller holds the lock the worker needs."""
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'runtime/nvn/vulkan/exec.c').read_text()


def cut(start, end):
    begin = source.index(start)
    return source[begin:source.index(end, begin)]


harness = r'''
#include <assert.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <pthread.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#define SDL_Delay(ms) usleep((ms) * 1000)
static _Atomic int executed;
static uint64_t renderer_fence_seq(void) { return 1; }
static void nvn_sync_set_seq(uint64_t guest, uint64_t seq) { (void)guest; (void)seq; }
static void renderer_submit_now(void) {}
''' + cut('static pthread_mutex_t backend_mu;', '// Hold off new backend entries') \
    + cut('typedef enum { VK_WORK_EXEC', 'static void backend_execute_acquired(') + r'''
static void backend_execute_acquired(const void *commands, uint64_t handle) {
    (void)commands; (void)handle;
    vk_backend_lock(); usleep(1000); atomic_fetch_add(&executed, 1); vk_backend_unlock();
}
''' + cut('static void *vk_work_loop(', 'bool vk_async_enqueue_fence(') + r'''
int main(void) {
    alarm(10);  // a deadlock ends the test
    VkWorkItem item = {VK_WORK_EXEC, 1, NULL};
    // Outside the lock: a drain still waits for everything queued.
    for (int i = 0; i < 20; i++) vk_work_push(&item);
    vk_async_drain();
    assert(atomic_load(&executed) == 20);
    // A present holds the lock and flushes (a capture) after another guest thread queued more work.
    vk_backend_lock();
    vk_backend_lock();  // (recursive)
    vk_work_push(&item);
    vk_async_drain();
    assert(atomic_load(&executed) == 20);  // it cannot have run yet
    vk_backend_unlock();
    vk_async_drain();  // still held once
    vk_backend_unlock();
    vk_async_drain();
    assert(atomic_load(&executed) == 21);
    puts("PASS: drains wait outside the backend lock and never deadlock inside it");
}
'''
with tempfile.TemporaryDirectory(prefix='async-drain-') as temporary:
    temporary = Path(temporary)
    cfile = temporary / 'drain.c'
    cfile.write_text(harness)
    exe = temporary / 'drain'
    subprocess.run(shlex.split(os.environ.get('CC', 'clang')) + ['-std=gnu11', '-D_GNU_SOURCE', '-pthread', str(cfile), '-o', str(exe)], check=True)
    subprocess.run([str(exe)], check=True, timeout=15)
