//! A wasm host's memory: the browser's host's global allocator, and the engine's in a browser.
//! Small allocations (to 32 KiB) are slots of a power of two in size, each size's from 64 KiB pages
//! of its own, a freed slot kept on its size's list (the list's link in the slot's last word, while
//! it is free), as Zig's allocator for wasm (std.heap.WasmAllocator, which the Zig host used) has
//! them. Bigger ones are whole pages, as many as they need: from the free runs of pages, first by
//! address (the first that fits, split), or from memory grown. A run freed joins the free runs
//! beside it, so what a big allocation let go of serves any size after it, and one that grows (a
//! list doubling) grows where it is when what follows it is free or is memory's end. Memory is
//! never given back to the browser (wasm can't shrink it): the least it can be is what was in use
//! at the busiest moment, and this keeps it near that (D-158).

use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;

const WORD: usize = size_of::<usize>();
const PAGE: usize = 64 * 1024;
/// The smallest slot: 8 bytes (room for the free list's link), class 0.
const MIN_CLASS: u32 = 3;
/// Slots of 8 bytes to 32 KiB.
const SIZE_CLASSES: usize = (PAGE.ilog2() - MIN_CLASS) as usize;

struct Brk {
    /// Each size's next slot never used (at a page's end: a new page).
    next_addrs: [usize; SIZE_CLASSES],
    /// Each size's freed slots, the last freed first.
    frees: [usize; SIZE_CLASSES],
    /// The first free run of pages (0: none). A free run's first word is its length in pages, its
    /// second the next run's address (a greater one; 0 after the last).
    runs: usize,
}

/// The allocator's state: one, the wasm being single-threaded.
struct State(UnsafeCell<Brk>);

unsafe impl Sync for State {}

static BRK: State = State(UnsafeCell::new(Brk {
    next_addrs: [0; SIZE_CLASSES],
    frees: [0; SIZE_CLASSES],
    runs: 0,
}));

fn state() -> &'static mut Brk {
    unsafe { &mut *BRK.0.get() }
}

/// The slot `len` bytes aligned to `alignment` take: its size, a power of two, at least 8.
fn slot_of(len: usize, alignment: usize) -> Option<usize> {
    len.max(alignment).max(1 << MIN_CLASS).checked_next_power_of_two()
}

/// A slot's size class: log2 of its size, less the smallest's.
fn class_of(slot: usize) -> usize {
    (slot.ilog2() - MIN_CLASS) as usize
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

/// `len` bytes aligned to `alignment` (a power of two, at most a page), or null when memory can't
/// grow.
pub fn alloc(len: usize, alignment: usize) -> *mut u8 {
    let brk = state();
    let Some(slot) = slot_of(len, alignment) else { return core::ptr::null_mut() };
    let class = class_of(slot);
    if class < SIZE_CLASSES {
        let top = brk.frees[class];
        if top != 0 {
            brk.frees[class] = unsafe { *link(top, slot) };
            return top as *mut u8;
        }
        let next = brk.next_addrs[class];
        if next.is_multiple_of(PAGE) {
            let addr = take_pages(brk, 1);
            if addr == 0 {
                return core::ptr::null_mut();
            }
            brk.next_addrs[class] = addr + slot;
            return addr as *mut u8;
        }
        brk.next_addrs[class] = next + slot;
        return next as *mut u8;
    }
    take_pages(brk, pages_for(len)) as *mut u8
}

/// `len` bytes at `addr` (as allocated, or resized to), freed: a slot on its size's list, pages
/// among the free runs.
pub fn free(addr: *mut u8, len: usize, alignment: usize) {
    let brk = state();
    let addr = addr as usize;
    let Some(slot) = slot_of(len, alignment) else { return };
    let class = class_of(slot);
    if class < SIZE_CLASSES {
        unsafe { *link(addr, slot) = brk.frees[class] };
        brk.frees[class] = addr;
    } else {
        give_pages(brk, addr, pages_for(len));
    }
}

/// Whether `len` bytes at `addr` can become `new_len` where they are: in the same slot, or, pages,
/// fewer of them (the rest freed), or more taken from a free run that follows them or from memory
/// grown where they end it.
pub fn resize(addr: *mut u8, len: usize, alignment: usize, new_len: usize) -> bool {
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

/// `n` pages: the first free run long enough (the rest of it still free), or memory grown (only by
/// what the last run lacks, when it ends where memory does). 0 if memory can't grow.
fn take_pages(brk: &mut Brk, n: usize) -> usize {
    let (mut before, mut at) = (0, brk.runs);
    let mut last = (0, 0);
    while at != 0 {
        let (pages, next) = unsafe { (*run_pages(at), *run_next(at)) };
        if pages >= n {
            if pages == n {
                unlink(brk, before, next);
            } else {
                let rest = at + n * PAGE;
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
        at = unsafe { *run_next(at) };
    }
    let (mut start, mut pages, mut next) = (addr, n, at);
    if at != 0 && addr + n * PAGE == at {
        unsafe {
            pages += *run_pages(at);
            next = *run_next(at);
        }
    }
    if before != 0 && before + unsafe { *run_pages(before) } * PAGE == addr {
        start = before;
        pages += unsafe { *run_pages(before) };
        unsafe {
            *run_pages(start) = pages;
            *run_next(start) = next;
        }
        return;
    }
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
        at = unsafe { *run_next(at) };
    }
    if at == end {
        let (pages, next) = unsafe { (*run_pages(at), *run_next(at)) };
        if pages >= n {
            if pages == n {
                unlink(brk, before, next);
            } else {
                let rest = at + n * PAGE;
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

// Elsewhere (`cargo check` on the machine's own target) there is nothing to grow.
#[cfg(all(not(target_arch = "wasm32"), not(test)))]
fn grow(_pages: usize) -> usize {
    0
}

#[cfg(all(not(target_arch = "wasm32"), not(test)))]
fn memory_end() -> usize {
    0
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

unsafe impl GlobalAlloc for Memory {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        alloc(layout.size(), layout.align())
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        free(ptr, layout.size(), layout.align())
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        if resize(ptr, layout.size(), layout.align(), new_size) {
            return ptr;
        }
        let moved = alloc(new_size, layout.align());
        if !moved.is_null() {
            unsafe { core::ptr::copy_nonoverlapping(ptr, moved, layout.size().min(new_size)) };
            free(ptr, layout.size(), layout.align());
        }
        moved
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Fills `len` bytes at `at` with `byte`, and checks them.
    fn fill(at: *mut u8, len: usize, byte: u8) {
        unsafe { core::ptr::write_bytes(at, byte, len) };
    }

    fn holds(at: *mut u8, len: usize, byte: u8) -> bool {
        (0..len).all(|i| unsafe { *at.add(i) } == byte)
    }

    // One test: the allocator's state is the program's, and tests run on threads at once.
    #[test]
    fn slots_and_runs_of_pages_are_used_again_and_joined() {
        // Small slots: a freed one is the next of its size.
        let a = alloc(24, 8);
        let b = alloc(24, 8);
        assert_ne!(a, b);
        assert_eq!(
            b as usize - a as usize,
            32,
            "24 bytes take a slot of 32, no room kept for a link"
        );
        free(a, 24, 8);
        assert_eq!(alloc(20, 8), a);
        // Big ones: whole pages, as many as they need (65 pages for a little over 4 MiB, not 128).
        let end = memory_end();
        let big = alloc(65 * PAGE - 10, 8);
        assert_eq!(memory_end() - end, 65 * PAGE, "grown by what it needs");
        fill(big, 65 * PAGE - 10, 7);
        // Freed runs side by side join, and serve a bigger one without growing.
        let (x, y, z) = (alloc(2 * PAGE, 8), alloc(3 * PAGE, 8), alloc(PAGE + 1, 8));
        free(x, 2 * PAGE, 8);
        free(z, PAGE + 1, 8);
        free(y, 3 * PAGE, 8);
        let grown = memory_end();
        let joined = alloc(7 * PAGE, 8);
        assert_eq!(joined, x, "the three runs joined");
        assert_eq!(memory_end(), grown, "nothing grown");
        // A run split: what is left serves the next.
        free(joined, 7 * PAGE, 8);
        let first = alloc(4 * PAGE, 8);
        let second = alloc(3 * PAGE, 8);
        assert_eq!((first, second as usize), (x, x as usize + 4 * PAGE));
        // Growing where it is: into the free run that follows, then at memory's end.
        free(second, 3 * PAGE, 8);
        assert!(resize(first, 4 * PAGE, 8, 6 * PAGE), "into the run after it");
        let last = alloc(2 * PAGE, 8);
        fill(last, 2 * PAGE, 3);
        assert!(last as usize + 2 * PAGE == memory_end() || resize(last, 2 * PAGE, 8, 2 * PAGE));
        if last as usize + 2 * PAGE == memory_end() {
            assert!(resize(last, 2 * PAGE, 8, 5 * PAGE), "at memory's end, memory grows under it");
            assert!(holds(last, 2 * PAGE, 3));
            // Shrunk: its end freed, and used again.
            assert!(resize(last, 5 * PAGE, 8, PAGE));
            assert_eq!(alloc(4 * PAGE, 8) as usize, last as usize + PAGE);
        }
        assert!(holds(big, 65 * PAGE - 10, 7), "nothing else wrote over it");
        // Many of every size, freed and made again, never overlapping.
        let mut live: Vec<(*mut u8, usize, u8)> = Vec::new();
        let mut seed = 0x9E37_79B9_7F4A_7C15u64;
        for round in 0..20_000u32 {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            if live.len() > 200 || (seed.is_multiple_of(3) && !live.is_empty()) {
                let (at, len, byte) = live.swap_remove((seed as usize / 3) % live.len());
                assert!(holds(at, len, byte), "round {round}: {len} bytes kept");
                free(at, len, 8);
            } else {
                let len = match seed % 10 {
                    0 => 40_000 + (seed as usize % 300_000),
                    _ => 1 + (seed as usize % 3000),
                };
                let at = alloc(len, 8);
                assert!(!at.is_null());
                let byte = (round % 251) as u8;
                fill(at, len, byte);
                live.push((at, len, byte));
            }
        }
        for (at, len, byte) in live {
            assert!(holds(at, len, byte));
            free(at, len, 8);
        }
    }
}
