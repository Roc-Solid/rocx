//! One way to take a lock (`locked`), for every lock around the host's own maps and lists: a
//! poisoned one's value is taken as it is. A panic is caught where it happens and answered
//! (`hosted::guarded`), and each of these holds a value that is whole between two statements, so
//! one call's panic under the lock mustn't fail every call after it, as `lock().unwrap()` would.
//!
//! The lock around a database's connection isn't taken so (`db::sqlite`, `db::turso`): poisoned, it
//! says a statement panicked on that connection, which then runs nothing more and is closed.

use std::sync::{Mutex, MutexGuard, PoisonError};

pub trait Locked<T> {
    /// The lock, held; its value as it is if a panic poisoned it.
    fn locked(&self) -> MutexGuard<'_, T>;
}

impl<T> Locked<T> for Mutex<T> {
    fn locked(&self) -> MutexGuard<'_, T> {
        self.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_lock_a_panic_poisoned_still_gives_its_value() {
        let lock = std::sync::Arc::new(Mutex::new(vec![1]));
        let other = lock.clone();
        let ended = std::thread::spawn(move || {
            let mut held = other.locked();
            held.push(2);
            panic!("under the lock");
        })
        .join();
        assert!(ended.is_err() && lock.is_poisoned());
        assert_eq!(*lock.locked(), [1, 2]);
    }
}
