//! The engine's per-thread state without std: `local!` is `thread_local!` where there are threads
//! (the `std` feature: a server renders on several), and a plain static where there is one (a
//! browser's wasm), both used as `NAME.with(|value| …)`.

#[cfg(feature = "std")]
macro_rules! local {
    ($(#[$meta:meta])* static $name:ident: $t:ty = $init:expr;) => {
        std::thread_local! { $(#[$meta])* static $name: $t = const { $init }; }
    };
}

#[cfg(not(feature = "std"))]
macro_rules! local {
    ($(#[$meta:meta])* static $name:ident: $t:ty = $init:expr;) => {
        $(#[$meta])* static $name: crate::slot::Local<$t> = crate::slot::Local::new($init);
    };
}

/// A value for the one thread there is (no_std: a browser's wasm runs the engine on its main thread
/// alone), read as a `thread_local!`'s is.
#[cfg(not(feature = "std"))]
pub struct Local<T>(T);

// SAFETY: without `std` the engine is built for a browser's wasm32 alone, which has one thread
// (anything else is refused below), so nothing reads a `Local` from another thread.
#[cfg(not(feature = "std"))]
unsafe impl<T> Sync for Local<T> {}

// What makes `Local` sound: without `std`, wasm32 with no threads.
#[cfg(all(
    not(feature = "std"),
    not(all(target_arch = "wasm32", not(target_feature = "atomics")))
))]
compile_error!("rocx-engine without `std` is for a browser's wasm32, which has one thread");

#[cfg(not(feature = "std"))]
impl<T> Local<T> {
    pub const fn new(value: T) -> Self {
        Local(value)
    }

    pub fn with<R>(&'static self, f: impl FnOnce(&T) -> R) -> R {
        f(&self.0)
    }
}
