// The guard around every call into Roc. Roc's ABI says `roc_crashed` must never return: it ends
// the process, or longjmps out of the Roc code that called it. The host does the second, so a
// crash (`crash`, an integer overflowing) ends one request, not the server.
//
// `rocx_guarded` calls `call(data)` with a jump target set; `rocx_guard_escape`, called by
// `roc_crashed` (and by a call cut off at its deadline: preempt.rs), jumps back to it, and
// `rocx_guarded` returns 1. The frames it skips are Roc's, and the host's trampoline, which holds
// nothing to drop; a hosted function that calls back into Roc does so through a guard of its own,
// so a crash never skips one of its frames.
//
// `current` is the thread's, but belongs to the call running on it: one that pauses swaps it out
// (`rocx_guard_swap`), and back in when it resumes.
//
// `_setjmp` and `_longjmp`, not `setjmp` and `longjmp`: on macOS those also save and restore the
// thread's signal mask, a system call each time (about 225 ns a guarded call on an M5, against 5),
// and every computation of a render is a guarded call. (In musl the two are one function.) So never
// escape from inside a signal's handler: the signal would stay blocked on the thread. preempt.rs's
// doesn't: a call past its deadline escapes once the handler has returned, which puts the mask back.
#include <setjmp.h>
#include <stddef.h>

static _Thread_local jmp_buf *current = NULL;

int rocx_guarded(void (*call)(void *), void *data) {
    jmp_buf here;
    jmp_buf *volatile outer = current;
    current = &here;
    if (_setjmp(here) != 0) {
        current = outer;
        return 1;
    }
    call(data);
    current = outer;
    return 0;
}

int rocx_guard_active(void) {
    return current != NULL;
}

void rocx_guard_escape(void) {
    _longjmp(*current, 1);
}

// The running call's jump target, swapped for `with`: a call into Roc that pauses (a coroutine:
// coroutine.rs) takes its own out, so the calls that run on this thread meanwhile have theirs, and
// puts it back when it resumes. Its target is on its own stack, so a crash never leaves it.
void *rocx_guard_swap(void *with) {
    jmp_buf *was = current;
    current = (jmp_buf *)with;
    return was;
}
