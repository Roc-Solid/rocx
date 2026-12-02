//! A wasm host's memory: the browser's host's global allocator, and the engine's in a browser.
//! Small allocations (to 32 KiB) are slots of a few sizes, four to each doubling from 32 bytes (40,
//! 48, 56, 64, 80, 96, …: an eighth of a slot lost on average, where sizes of a power of two lost a
//! quarter), all carved from the pages the sizes share (a page to each size would be most of what
//! a small app holds): slots to 1 KiB from an 8 KiB chunk of their size's own, bigger slots one at
//! a time. A freed slot is kept on its size's list (the list's link in the slot's last word, while
//! it is free), as Zig's allocator for wasm (std.heap.WasmAllocator, which the Zig host used) keeps
//! them. Bigger ones are whole pages, as many as they need: from the free runs of pages, first by
//! address (the first that fits, split), or from memory grown. A run freed joins the free runs
//! beside it, so what a big allocation let go of serves any size after it, and one that grows (a
//! list doubling) grows where it is when what follows it is free or is memory's end. Memory is
//! never given back to the browser (wasm can't shrink it): the least it can be is what was in use
//! at the busiest moment, and this keeps it near that (D-158).
//!
//! # Safety
//!
//! The unsafe blocks here rest on three invariants, which their comments name:
//!
//! - **One thread.** The state is used by one call at a time: the module is built only for wasm32,
//!   whose wasm has one thread (the crate refuses wasm's threads), and for its own test, one test.
//!   Nothing here calls out (but `memory.grow`), so no call re-enters another, and the one
//!   `&mut Brk` each function takes (`state`) is the only one.
//! - **Slots.** A slot (8 bytes to 32 KiB, a multiple of 8) is carved from a span of the shared
//!   page (`span` to `span_end`, a page `take_pages` gave), which no other span or slot overlaps:
//!   a small size's from its chunk (`next_addrs` to `ends`), each at a multiple of its size from
//!   the chunk's start; a bigger one is a span itself. A span starts at a multiple of its size's
//!   lowest bit, so a slot is aligned to that, and `slot_of` gives a size whose lowest bit is the
//!   alignment asked or more. A freed slot is on its size's list, the next one's address in its
//!   last word, until it is handed out again.
//! - **Runs.** The runs list holds, by address, each free run of whole pages in the wasm's memory
//!   (`memory.grow`'s pages, which nothing else uses): a run's first word is its length in pages,
//!   its second the next run's address, and it is the allocator's until it is taken.
//!
//! `free` and `resize` take what `alloc` gave, with the length and alignment it was asked with:
//! their callers' promise (each one's `# Safety`), which `Memory`'s callers have from `GlobalAlloc`'s
//! contract.

use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;

const WORD: usize = size_of::<usize>();
const PAGE: usize = 64 * 1024;
/// The smallest slot: 8 bytes (room for the free list's link), class 0.
const MIN_SLOT: usize = 8;
/// The biggest: half a page.
const MAX_SLOT: usize = PAGE / 2;
/// Slots of 8, 16, 24 and 32 bytes, then four sizes to each of the ten doublings to 32 KiB.
const SIZE_CLASSES: usize = 4 + 4 * 10;
/// Slots to this size are carved from a chunk of their size's, bigger ones one at a time.
const CHUNKED: usize = 1024;
const CHUNK: usize = 8 * 1024;

struct Brk {
    /// Each small size's next slot never used, and where its chunk ends (no room there for one
    /// more: a new chunk).
    next_addrs: [usize; SIZE_CLASSES],
    ends: [usize; SIZE_CLASSES],
    /// What is left of the page the sizes share: where the next span starts, and the page's end.
    span: usize,
    span_end: usize,
    /// Each size's freed slots, the last freed first.
    frees: [usize; SIZE_CLASSES],
    /// The first free run of pages (0: none). A free run's first word is its length in pages, its
    /// second the next run's address (a greater one; 0 after the last).
    runs: usize,
}

/// The allocator's state: one, the wasm being single-threaded.
struct State(UnsafeCell<Brk>);

// SAFETY: One thread: built only for wasm32's one thread and the module's one test, so the state is
// never shared between threads.
unsafe impl Sync for State {}

static BRK: State = State(UnsafeCell::new(Brk {
    next_addrs: [0; SIZE_CLASSES],
    ends: [0; SIZE_CLASSES],
    span: 0,
    span_end: 0,
    frees: [0; SIZE_CLASSES],
    runs: 0,
}));

/// The state, for one call (One thread).
fn state() -> &'static mut Brk {
    // SAFETY: One thread: each public function takes this once, and no call runs inside another,
    // so no other reference to the state is alive while this one is.
    unsafe { &mut *BRK.0.get() }
}

/// The slot `len` bytes aligned to `alignment` take: its size, the least of the sizes that holds
/// them and is aligned so (Slots), or a power of two past the biggest slot for what takes pages.
fn slot_of(len: usize, alignment: usize) -> Option<usize> {
    let len = len.max(MIN_SLOT);
    if len <= MAX_SLOT {
        // A quarter of the power of two below it between sizes: 8 bytes to 64.
        let step = if len <= 32 { MIN_SLOT } else { 1 << ((len - 1).ilog2() - 2) };
        let slot = len.next_multiple_of(step);
        if slot.isolate_lowest_one() >= alignment {
            return Some(slot);
        }
    }
    len.max(alignment).checked_next_power_of_two()
}

/// A slot's size class: 0 to 3 for 8 to 32 bytes, then four to a doubling; `SIZE_CLASSES` or more
/// for what takes pages.
fn class_of(slot: usize) -> usize {
    if slot <= 32 {
        return slot / MIN_SLOT - 1;
    }
    // 2^above < slot <= 2^(above + 1).
    let above = (slot - 1).ilog2() as usize;
    4 + (above - 5) * 4 + ((slot - (1 << above)) >> (above - 2)) - 1
}

fn pages_for(len: usize) -> usize {
    len.div_ceil(PAGE)
}

/// The link to the next free slot, in a free slot's last word.
fn link(addr: usize, slot: usize) -> *mut usize {
    (addr + slot - WORD) as *mut usize
}

/// A free run's length in pages, and the next run's address.
fn run_pages(run: usize) -> *mut usize {
    run as *mut usize
}

fn run_next(run: usize) -> *mut usize {
    (run + WORD) as *mut usize
}

/// `len` bytes aligned to `alignment` (a power of two), or null when memory can't grow, or the
/// alignment is more than a page's (pages are all this aligns to).
pub fn alloc(len: usize, alignment: usize) -> *mut u8 {
    if alignment > PAGE {
        return core::ptr::null_mut();
    }
    let brk = state();
    let Some(slot) = slot_of(len, alignment) else { return core::ptr::null_mut() };
    let class = class_of(slot);
    if class < SIZE_CLASSES {
        let top = brk.frees[class];
        if top != 0 {
            // SAFETY: Slots: `top` heads this size's free list, so it is a free slot of `slot`
            // bytes, whose last word holds the next one's address.
            brk.frees[class] = unsafe { *link(top, slot) };
            return top as *mut u8;
        }
        let next = brk.next_addrs[class];
        if next + slot <= brk.ends[class] {
            brk.next_addrs[class] = next + slot;
            return next as *mut u8;
        }
        // No room for one more in this size's chunk (or no chunk yet, or a size without one): a
        // new chunk, what the last one had left over (less than a slot) not used; or the slot alone.
        let room = if slot <= CHUNKED { CHUNK } else { slot };
        let addr = take_span(brk, room, slot.isolate_lowest_one());
        if addr != 0 && slot <= CHUNKED {
            brk.next_addrs[class] = addr + slot;
            brk.ends[class] = addr + room;
        }
        return addr as *mut u8;
    }
    take_pages(brk, pages_for(len)) as *mut u8
}

/// `len` bytes at `addr` (as allocated, or resized to), freed: a slot on its size's list, pages
/// among the free runs.
///
/// # Safety
///
/// `addr` is what `alloc` gave for `len` bytes (or `resize` made them) aligned to `alignment`, not
/// freed yet, and nothing uses it after.
pub unsafe fn free(addr: *mut u8, len: usize, alignment: usize) {
    let brk = state();
    let addr = addr as usize;
    let Some(slot) = slot_of(len, alignment) else { return };
    let class = class_of(slot);
    if class < SIZE_CLASSES {
        // SAFETY: Slots: the caller's `addr` is a slot of `slot` bytes, the caller's no longer, so
        // its last word is ours to hold the list's link.
        unsafe { *link(addr, slot) = brk.frees[class] };
        brk.frees[class] = addr;
    } else {
        give_pages(brk, addr, pages_for(len));
    }
}

/// Whether `len` bytes at `addr` can become `new_len` where they are: in the same slot, or, pages,
/// fewer of them (the rest freed), or more taken from a free run that follows them or from memory
/// grown where they end it.
///
/// # Safety
///
/// `addr` is what `alloc` gave for `len` bytes (or `resize` made them) aligned to `alignment`, not
/// freed yet; when this answers true, it holds `new_len` bytes, and its pages past them are freed.
pub unsafe fn resize(addr: *mut u8, len: usize, alignment: usize, new_len: usize) -> bool {
    let (Some(old_slot), Some(new_slot)) = (slot_of(len, alignment), slot_of(new_len, alignment))
    else {
        return false;
    };
    if class_of(old_slot) < SIZE_CLASSES || class_of(new_slot) < SIZE_CLASSES {
        return old_slot == new_slot;
    }
    let brk = state();
    let addr = addr as usize;
    let (old, new) = (pages_for(len), pages_for(new_len));
    if new <= old {
        if new < old {
            give_pages(brk, addr + new * PAGE, old - new);
        }
        return true;
    }
    extend_pages(brk, addr + old * PAGE, new - old)
}

/// `len` bytes (half a page at most) at a multiple of `alignment` (a power of two, `len`'s lowest
/// bit or less): the next of the page the sizes share, or the first of a new page when that one
/// hasn't the room (what it had left is not used). 0 if memory can't grow.
fn take_span(brk: &mut Brk, len: usize, alignment: usize) -> usize {
    let mut addr = brk.span.next_multiple_of(alignment);
    if brk.span == 0 || addr + len > brk.span_end {
        addr = take_pages(brk, 1);
        if addr == 0 {
            return 0;
        }
        brk.span_end = addr + PAGE;
    }
    brk.span = addr + len;
    addr
}

/// `n` pages: the first free run long enough (the rest of it still free), or memory grown (only by
/// what the last run lacks, when it ends where memory does). 0 if memory can't grow.
fn take_pages(brk: &mut Brk, n: usize) -> usize {
    let (mut before, mut at) = (0, brk.runs);
    let mut last = (0, 0);
    while at != 0 {
        // SAFETY: Runs: `at` is on the runs list, a free run whose first two words are its own.
        let (pages, next) = unsafe { (*run_pages(at), *run_next(at)) };
        if pages >= n {
            if pages == n {
                unlink(brk, before, next);
            } else {
                let rest = at + n * PAGE;
                // SAFETY: Runs: the run has more than `n` pages, so `rest` starts a free page of
                // it, which becomes the run that is left.
                unsafe {
                    *run_pages(rest) = pages - n;
                    *run_next(rest) = next;
                }
                unlink(brk, before, rest);
            }
            return at;
        }
        last = (before, at);
        before = at;
        at = next;
    }
    let (before_last, last) = last;
    if last != 0 {
        // SAFETY: Runs: `last` is the last run on the list.
        let pages = unsafe { *run_pages(last) };
        if last + pages * PAGE == memory_end() {
            if grow(n - pages) == 0 {
                return 0;
            }
            unlink(brk, before_last, 0);
            return last;
        }
    }
    grow(n)
}

/// `n` pages at `addr`, freed: among the runs by address, joined to the runs just before and after.
fn give_pages(brk: &mut Brk, addr: usize, n: usize) {
    let (mut before, mut at) = (0, brk.runs);
    while at != 0 && at < addr {
        before = at;
        // SAFETY: Runs: `at` is on the runs list.
        at = unsafe { *run_next(at) };
    }
    let (mut start, mut pages, mut next) = (addr, n, at);
    if at != 0 && addr + n * PAGE == at {
        // SAFETY: Runs: `at` is on the runs list.
        unsafe {
            pages += *run_pages(at);
            next = *run_next(at);
        }
    }
    // SAFETY: Runs: `before` (not 0) is on the runs list.
    if before != 0 && before + unsafe { *run_pages(before) } * PAGE == addr {
        start = before;
        // SAFETY: as above.
        pages += unsafe { *run_pages(before) };
        // SAFETY: Runs: `start` is the run before, which takes in the pages freed.
        unsafe {
            *run_pages(start) = pages;
            *run_next(start) = next;
        }
        return;
    }
    // SAFETY: the caller's pages at `addr` (= `start`) are the allocator's again (`free`'s and
    // `resize`'s promise): a run, its first two words written here.
    unsafe {
        *run_pages(start) = pages;
        *run_next(start) = next;
    }
    unlink(brk, before, start);
}

/// `n` more pages at `end` (where an allocation ends): from the free run that starts there, or from
/// memory grown when `end` is memory's end.
fn extend_pages(brk: &mut Brk, end: usize, n: usize) -> bool {
    let (mut before, mut at) = (0, brk.runs);
    while at != 0 && at < end {
        before = at;
        // SAFETY: Runs: `at` is on the runs list.
        at = unsafe { *run_next(at) };
    }
    if at == end {
        // SAFETY: Runs: `at` (= `end`, not 0 as allocations aren't at 0) is on the runs list.
        let (pages, next) = unsafe { (*run_pages(at), *run_next(at)) };
        if pages >= n {
            if pages == n {
                unlink(brk, before, next);
            } else {
                let rest = at + n * PAGE;
                // SAFETY: Runs: the run has more than `n` pages, so `rest` starts a free page of
                // it, which becomes the run that is left.
                unsafe {
                    *run_pages(rest) = pages - n;
                    *run_next(rest) = next;
                }
                unlink(brk, before, rest);
            }
            return true;
        }
        // Too short: unless it ends memory, which grows by what it lacks.
        if at + pages * PAGE == memory_end() && grow(n - pages) != 0 {
            unlink(brk, before, next);
            return true;
        }
        return false;
    }
    end == memory_end() && grow(n) != 0
}

/// The link from the run `before` (0: the list's start) to `to`.
fn unlink(brk: &mut Brk, before: usize, to: usize) {
    if before == 0 {
        brk.runs = to;
    } else {
        // SAFETY: Runs: `before` (not 0) is on the runs list.
        unsafe { *run_next(before) = to };
    }
}

/// `n` new pages at memory's end: their address, or 0 if memory can't grow.
#[cfg(target_arch = "wasm32")]
fn grow(pages: usize) -> usize {
    match core::arch::wasm32::memory_grow(0, pages * (PAGE / 65536)) {
        usize::MAX => 0,
        page => page * 65536,
    }
}

#[cfg(target_arch = "wasm32")]
fn memory_end() -> usize {
    core::arch::wasm32::memory_size(0) * 65536
}

// The tests' memory: a region of the machine's, grown a page at a time as wasm's is.
#[cfg(all(not(target_arch = "wasm32"), test))]
mod fake {
    use super::PAGE;
    use core::sync::atomic::{AtomicUsize, Ordering};

    const PAGES: usize = 4096;
    static BASE: AtomicUsize = AtomicUsize::new(0);
    static USED: AtomicUsize = AtomicUsize::new(0);

    fn base() -> usize {
        if BASE.load(Ordering::Relaxed) == 0 {
            let layout = std::alloc::Layout::from_size_align(PAGES * PAGE, PAGE).unwrap();
            // SAFETY: the layout's size is nonzero.
            BASE.store(unsafe { std::alloc::alloc_zeroed(layout) } as usize, Ordering::Relaxed);
        }
        BASE.load(Ordering::Relaxed)
    }

    pub fn grow(pages: usize) -> usize {
        let used = USED.load(Ordering::Relaxed);
        if used + pages > PAGES {
            return 0;
        }
        USED.store(used + pages, Ordering::Relaxed);
        base() + used * PAGE
    }

    pub fn memory_end() -> usize {
        base() + USED.load(Ordering::Relaxed) * PAGE
    }
}

#[cfg(all(not(target_arch = "wasm32"), test))]
use fake::{grow, memory_end};

/// The host's own allocations (its logs and lists) come from the same memory.
pub struct Memory;

// SAFETY: `alloc` answers null, or a block of at least the layout's size aligned to its alignment
// that no other live block overlaps (Slots: a slot of at least the size, aligned to its lowest
// bit, which is the alignment or more; Runs: whole pages, aligned to 64 KiB, for a bigger one; null
// for an alignment past a page's). `realloc` keeps the contents up to
// the smaller size, as below.
unsafe impl GlobalAlloc for Memory {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        alloc(layout.size(), layout.align())
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        // SAFETY: GlobalAlloc's contract: `ptr` is a block this allocator gave for `layout`, which
        // the caller won't use again.
        unsafe { free(ptr, layout.size(), layout.align()) }
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        // SAFETY: GlobalAlloc's contract: `ptr` is a live block this allocator gave for `layout`.
        if unsafe { resize(ptr, layout.size(), layout.align(), new_size) } {
            return ptr;
        }
        let moved = alloc(new_size, layout.align());
        if !moved.is_null() {
            // SAFETY: `ptr` holds `layout.size()` bytes (the contract), `moved` a new block of
            // `new_size`, and two live blocks never overlap; then `ptr` is freed, which the caller
            // won't use once it has `moved`.
            unsafe {
                core::ptr::copy_nonoverlapping(ptr, moved, layout.size().min(new_size));
                free(ptr, layout.size(), layout.align());
            }
        }
        moved
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `free`, of a block the test holds.
    fn release(at: *mut u8, len: usize, alignment: usize) {
        // SAFETY: each caller's `at` is a live block `alloc` gave (or `resize` made) for `len`
        // bytes aligned to `alignment`, which it doesn't use after.
        unsafe { free(at, len, alignment) }
    }

    /// `resize`, of a block the test holds.
    fn resized(at: *mut u8, len: usize, alignment: usize, new_len: usize) -> bool {
        // SAFETY: each caller's `at` is a live block `alloc` gave (or `resize` made) for `len`
        // bytes aligned to `alignment`.
        unsafe { resize(at, len, alignment, new_len) }
    }

    /// Fills `len` bytes at `at` with `byte`, and checks them.
    fn fill(at: *mut u8, len: usize, byte: u8) {
        // SAFETY: each caller's `at` is a live block of at least `len` bytes from `alloc`.
        unsafe { core::ptr::write_bytes(at, byte, len) };
    }

    fn holds(at: *mut u8, len: usize, byte: u8) -> bool {
        // SAFETY: as `fill`'s: a live block of at least `len` bytes.
        (0..len).all(|i| unsafe { *at.add(i) } == byte)
    }

    // One test: the allocator's state is the program's, and tests run on threads at once.
    #[test]
    fn slots_and_runs_of_pages_are_used_again_and_joined() {
        // Small slots: a freed one is the next of its size.
        let a = alloc(24, 8);
        let b = alloc(24, 8);
        assert_ne!(a, b);
        assert_eq!(b as usize - a as usize, 24, "24 bytes take a slot of 24, no room for a link");
        release(a, 24, 8);
        assert_eq!(alloc(20, 8), a);
        // Four sizes to a doubling, each aligned as asked: a size's lowest bit, or a power of two.
        let sizes = [(1, 8), (9, 16), (33, 40), (136, 160), (161, 192), (240, 256), (1025, 1280)];
        for (len, slot) in sizes {
            assert_eq!(slot_of(len, 8), Some(slot), "{len} bytes");
        }
        assert_eq!(slot_of(40, 16), Some(64), "40 bytes aligned to 16: not a slot of 40");
        assert_eq!(slot_of(136, 16), Some(160));
        assert_eq!(slot_of(100, 4096), Some(4096));
        let mut classes = Vec::new();
        for len in 1..=MAX_SLOT {
            let slot = slot_of(len, 1).unwrap();
            assert!(slot >= len && slot - len <= (len / 4).max(7), "{len} in {slot}");
            if classes.last() != Some(&slot) {
                classes.push(slot);
                assert_eq!(class_of(slot), classes.len() - 1, "the sizes in order: {slot}");
            }
        }
        assert_eq!(classes.len(), SIZE_CLASSES);
        assert!(class_of(slot_of(MAX_SLOT + 1, 8).unwrap()) >= SIZE_CLASSES, "pages past it");
        // The sizes share pages: a small one a chunk of its own, a bigger one a slot at a time.
        let fresh = alloc(1, 8);
        release(fresh, 1, 8);
        let (small, other, own) = (alloc(200, 8), alloc(300, 8), alloc(3000, 8));
        assert_eq!(small as usize / PAGE, other as usize / PAGE);
        assert!(
            small as usize + CHUNK <= other as usize || other as usize + CHUNK <= small as usize
        );
        assert_eq!(small as usize / PAGE, own as usize / PAGE, "no page to a size");
        assert!((own as usize).is_multiple_of(512), "3,072 bytes: aligned to its lowest bit");
        // A chunk's end: the next of its size starts another, no slot across the two.
        let mut held = vec![(small, 200), (other, 300), (own, 3000)];
        let mut before = alloc(1000, 8) as usize;
        held.push((before as *mut u8, 1000));
        for _ in 0..40 {
            let at = alloc(1000, 8) as usize;
            assert!(at >= before + 1024 || at + 1024 <= before, "no slot over another");
            assert!(at / PAGE == (at + 1023) / PAGE, "a slot inside one page");
            before = at;
            held.push((at as *mut u8, 1000));
        }
        for (at, len) in held {
            release(at, len, 8);
        }
        // Big ones: whole pages, as many as they need (65 pages for a little over 4 MiB, not 128).
        let end = memory_end();
        let big = alloc(65 * PAGE - 10, 8);
        assert_eq!(memory_end() - end, 65 * PAGE, "grown by what it needs");
        fill(big, 65 * PAGE - 10, 7);
        // Freed runs side by side join, and serve a bigger one without growing.
        let (x, y, z) = (alloc(2 * PAGE, 8), alloc(3 * PAGE, 8), alloc(PAGE + 1, 8));
        release(x, 2 * PAGE, 8);
        release(z, PAGE + 1, 8);
        release(y, 3 * PAGE, 8);
        let grown = memory_end();
        let joined = alloc(7 * PAGE, 8);
        assert_eq!(joined, x, "the three runs joined");
        assert_eq!(memory_end(), grown, "nothing grown");
        // A run split: what is left serves the next.
        release(joined, 7 * PAGE, 8);
        let first = alloc(4 * PAGE, 8);
        let second = alloc(3 * PAGE, 8);
        assert_eq!((first, second as usize), (x, x as usize + 4 * PAGE));
        // Growing where it is: into the free run that follows, then at memory's end.
        release(second, 3 * PAGE, 8);
        assert!(resized(first, 4 * PAGE, 8, 6 * PAGE), "into the run after it");
        let last = alloc(2 * PAGE, 8);
        fill(last, 2 * PAGE, 3);
        assert!(last as usize + 2 * PAGE == memory_end() || resized(last, 2 * PAGE, 8, 2 * PAGE));
        if last as usize + 2 * PAGE == memory_end() {
            assert!(resized(last, 2 * PAGE, 8, 5 * PAGE), "at memory's end, memory grows under it");
            assert!(holds(last, 2 * PAGE, 3));
            // Shrunk: its end freed, and used again.
            assert!(resized(last, 5 * PAGE, 8, PAGE));
            assert_eq!(alloc(4 * PAGE, 8) as usize, last as usize + PAGE);
        }
        assert!(holds(big, 65 * PAGE - 10, 7), "nothing else wrote over it");
        // Many of every size, freed and made again, never overlapping.
        let mut live: Vec<(*mut u8, usize, usize, u8)> = Vec::new();
        let mut seed = 0x9E37_79B9_7F4A_7C15u64;
        for round in 0..20_000u32 {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            if live.len() > 200 || (seed.is_multiple_of(3) && !live.is_empty()) {
                let (at, len, alignment, byte) = live.swap_remove((seed as usize / 3) % live.len());
                assert!(holds(at, len, byte), "round {round}: {len} bytes kept");
                release(at, len, alignment);
            } else {
                let len = match seed % 10 {
                    0 => 40_000 + (seed as usize % 300_000),
                    _ => 1 + (seed as usize % 3000),
                };
                let alignment = 1 << ((seed >> 40) % 7);
                let at = alloc(len, alignment);
                assert!(!at.is_null());
                assert!((at as usize).is_multiple_of(alignment), "{len} aligned to {alignment}");
                let byte = (round % 251) as u8;
                fill(at, len, byte);
                live.push((at, len, alignment, byte));
            }
        }
        for (at, len, alignment, byte) in live {
            assert!(holds(at, len, byte));
            release(at, len, alignment);
        }
    }
}
