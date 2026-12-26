//! The native host's Android half (D-063's spike): `librocx.so`, native/core and this, as the Kotlin
//! side (native/android/app) sees it. It is one library for every app and for the dev client: an
//! app's Roc is a WebAssembly module Kotlin hands it (D-267).
//!
//! - `Rocx.start(module, origin, path)` and `Rocx.send(id, name, value)` (Kotlin's `external fun`s) start
//!   the engine and pass it the views' events, on the main thread.
//! - Each flush's ops go to Kotlin's `Rocx.apply(ByteArray)`: one JNI call a batch, which the
//!   Kotlin applier walks (React Native's "mount items", for the same reason: a JNI call a view
//!   change is slow).
//! - Answers and timers come on other threads; they wake the main thread through a pipe its
//!   looper watches (`ALooper_addFd`), and the looper's callback runs `pump` there.
//! - `Browser.call!`'s native half (a plugin's: `audio.play`, `vibrate.pattern`) is Kotlin's
//!   `Rocx.call(name, arg, origin)`, on the main thread once a handler is done.
//! - `log` goes to logcat, tagged `rocx`.
//! - Motion (D-142): the engine asks for the display's frames (`Rocx.frames()`), and Kotlin's
//!   Choreographer calls `Rocx.tick(frameTimeNanos)` each one until it answers false; a hardware
//!   keyboard's keys come as `Rocx.key(id, name, value)`, answered with whether a handler took it.
//! - Navigation (D-138): `Rocx.back()` is Android's back (the history's entry before), `Rocx.files`
//!   says where the cookie jar is kept, and the engine asks Kotlin how far the screen is scrolled
//!   (`Rocx.scrollX`/`scrollY`), to scroll it (`Rocx.scrollTo`), to open what is elsewhere in
//!   the system's browser (`Rocx.open`), and a browser tab to sign in through (`Rocx.tab`, D-144).

use jni::JNIEnv;
use jni::JavaVM;
use jni::objects::{GlobalRef, JByteArray, JClass, JObject, JString, JValue};
use jni::sys::{JNI_VERSION_1_6, jint, jlong};
use rocx_native::{self as core, Level, Platform};
use std::ffi::{CString, c_int, c_void};
use std::sync::OnceLock;
use std::sync::atomic::{AtomicI32, Ordering};

static VM: OnceLock<JavaVM> = OnceLock::new();
/// Kotlin's `dev.rocx.phone.Rocx`, held for the looper's callback (whose thread's class loader
/// is the system's, which doesn't know the app's classes).
static ROCX: OnceLock<GlobalRef> = OnceLock::new();
/// The pipe's ends: other threads write a byte to wake the main thread.
static WAKE_WRITE: AtomicI32 = AtomicI32::new(-1);
static WAKE_READ: AtomicI32 = AtomicI32::new(-1);

#[repr(C)]
struct ALooper {
    _private: [u8; 0],
}

type LooperCallback = extern "C" fn(fd: c_int, events: c_int, data: *mut c_void) -> c_int;

#[link(name = "android")]
#[link(name = "log")]
unsafe extern "C" {
    fn ALooper_forThread() -> *mut ALooper;
    fn ALooper_addFd(
        looper: *mut ALooper,
        fd: c_int,
        ident: c_int,
        events: c_int,
        callback: Option<LooperCallback>,
        data: *mut c_void,
    ) -> c_int;
    fn __android_log_write(
        priority: c_int,
        tag: *const std::ffi::c_char,
        text: *const std::ffi::c_char,
    ) -> c_int;
}

const ALOOPER_POLL_CALLBACK: c_int = -2;
const ALOOPER_EVENT_INPUT: c_int = 1;

struct Android;

impl Platform for Android {
    fn wake(&self) {
        let fd = WAKE_WRITE.load(Ordering::Relaxed);
        if fd >= 0 {
            let byte = 1u8;
            // SAFETY: C: one byte of this frame's, to the wake pipe's end (`prepare`'s, never
            // closed).
            unsafe { libc::write(fd, &byte as *const u8 as *const c_void, 1) };
        }
    }

    fn apply(&self, ops: &[u8]) {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return };
        let Ok(mut env) = vm.get_env() else { return };
        let sent = (|| -> jni::errors::Result<()> {
            let bytes = env.byte_array_from_slice(ops)?;
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            env.call_static_method(
                &class,
                "apply",
                "([B)V",
                &[JValue::Object(&JObject::from(bytes))],
            )?;
            Ok(())
        })();
        if let Err(why) = sent {
            if env.exception_check().unwrap_or(false) {
                let _ = env.exception_describe();
                let _ = env.exception_clear();
            }
            self.log(Level::Error, &format!("rocx native: the applier failed: {why}"));
        }
    }

    fn frames(&self) {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return };
        let Ok(mut env) = vm.get_env() else { return };
        let asked = (|| -> jni::errors::Result<()> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            env.call_static_method(&class, "frames", "()V", &[])?;
            env.delete_local_ref(class)?;
            Ok(())
        })();
        if asked.is_err() && env.exception_check().unwrap_or(false) {
            let _ = env.exception_describe();
            let _ = env.exception_clear();
        }
    }

    /// Kotlin's `Rocx.restart()` (D-268): the process ends in it, when it can.
    fn restart(&self) -> bool {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return false };
        let Ok(mut env) = vm.get_env() else { return false };
        let asked = (|| -> jni::errors::Result<bool> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            env.call_static_method(&class, "restart", "()Z", &[])?.z()
        })();
        asked.unwrap_or_else(|_| {
            let _ = env.exception_describe();
            let _ = env.exception_clear();
            false
        })
    }

    fn call(&self, name: &str, arg: &str, origin: &str) -> bool {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return false };
        let Ok(mut env) = vm.get_env() else { return false };
        let called = (|| -> jni::errors::Result<bool> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let (name, arg, origin) =
                (env.new_string(name)?, env.new_string(arg)?, env.new_string(origin)?);
            let handled = env.call_static_method(
                &class,
                "call",
                "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Z",
                &[JValue::Object(&name), JValue::Object(&arg), JValue::Object(&origin)],
            )?;
            handled.z()
        })();
        match called {
            Ok(handled) => handled,
            Err(why) => {
                if env.exception_check().unwrap_or(false) {
                    let _ = env.exception_describe();
                    let _ = env.exception_clear();
                }
                self.log(
                    Level::Error,
                    &format!("rocx native: the native handler {name} failed: {why}"),
                );
                true
            }
        }
    }

    /// Kotlin's `Rocx.languages()` (D-164): the system's LocaleList, its tags.
    fn languages(&self) -> Vec<String> {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return Vec::new() };
        let Ok(mut env) = vm.get_env() else { return Vec::new() };
        let asked = (|| -> jni::errors::Result<String> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let tags =
                env.call_static_method(&class, "languages", "()Ljava/lang/String;", &[])?.l()?;
            let tags = JString::from(tags);
            let text = env.get_string(&tags).map(String::from).unwrap_or_default();
            env.delete_local_ref(tags)?;
            env.delete_local_ref(class)?;
            Ok(text)
        })();
        match asked {
            Ok(tags) => tags
                .split(',')
                .map(str::trim)
                .filter(|tag| !tag.is_empty())
                .map(str::to_string)
                .collect(),
            Err(_) => {
                let _ = env.exception_clear();
                Vec::new()
            }
        }
    }

    /// Kotlin's `Rocx.answer(name, arg, origin)` (D-159: `Calls.answer`): its answer, or none.
    fn ask(&self, name: &str, arg: &str, origin: &str) -> Option<String> {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return None };
        let Ok(mut env) = vm.get_env() else { return None };
        let asked = (|| -> jni::errors::Result<Option<String>> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let (name, arg, origin) =
                (env.new_string(name)?, env.new_string(arg)?, env.new_string(origin)?);
            let answer = env
                .call_static_method(
                    &class,
                    "answer",
                    "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;",
                    &[JValue::Object(&name), JValue::Object(&arg), JValue::Object(&origin)],
                )?
                .l()?;
            // Roc may ask many times in one of Kotlin's calls into it: each local reference let go of.
            env.delete_local_ref(class)?;
            env.delete_local_ref(name)?;
            env.delete_local_ref(arg)?;
            env.delete_local_ref(origin)?;
            if answer.is_null() {
                return Ok(None);
            }
            let answer = JString::from(answer);
            let text = env.get_string(&answer).map(String::from).ok();
            env.delete_local_ref(answer)?;
            Ok(text)
        })();
        match asked {
            Ok(answer) => answer,
            Err(why) => {
                if env.exception_check().unwrap_or(false) {
                    let _ = env.exception_describe();
                    let _ = env.exception_clear();
                }
                self.log(
                    Level::Error,
                    &format!("rocx native: the native answer {name} failed: {why}"),
                );
                None
            }
        }
    }

    /// Kotlin's `Rocx.measure(id, mode, width)`: the text view's size, StaticLayout's (D-137).
    fn measure(
        &self,
        id: u64,
        content: &core::layout::Content,
        width: core::layout::Width,
    ) -> (f32, f32) {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else {
            return core::layout::rough_measure(content, width);
        };
        let Ok(mut env) = vm.get_env() else { return core::layout::rough_measure(content, width) };
        let (mode, at_most) = match width {
            core::layout::Width::AtMost(w) => (0, w),
            core::layout::Width::MaxContent => (1, 0.0),
            core::layout::Width::MinContent => (2, 0.0),
        };
        let measured = (|| -> jni::errors::Result<i64> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let size = env.call_static_method(
                &class,
                "measure",
                "(JIF)J",
                &[JValue::Long(id as i64), JValue::Int(mode), JValue::Float(at_most)],
            )?;
            env.delete_local_ref(class)?;
            size.j()
        })();
        match measured {
            Ok(bits) => (f32::from_bits((bits >> 32) as u32), f32::from_bits(bits as u32)),
            Err(why) => {
                if env.exception_check().unwrap_or(false) {
                    let _ = env.exception_describe();
                    let _ = env.exception_clear();
                }
                self.log(Level::Error, &format!("rocx native: measuring text failed: {why}"));
                core::layout::rough_measure(content, width)
            }
        }
    }

    fn density(&self) -> f32 {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return 1.0 };
        let Ok(mut env) = vm.get_env() else { return 1.0 };
        let asked = (|| -> jni::errors::Result<f32> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            env.call_static_method(&class, "density", "()F", &[])?.f()
        })();
        asked.unwrap_or_else(|_| {
            let _ = env.exception_clear();
            1.0
        })
    }

    fn cache_dir(&self) -> Option<String> {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return None };
        let Ok(mut env) = vm.get_env() else { return None };
        let asked = (|| -> jni::errors::Result<String> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let dir =
                env.call_static_method(&class, "cacheDir", "()Ljava/lang/String;", &[])?.l()?;
            let dir = JString::from(dir);
            Ok(env.get_string(&dir).map(String::from).unwrap_or_default())
        })();
        match asked {
            Ok(dir) if !dir.is_empty() => Some(dir),
            Ok(_) => None,
            Err(_) => {
                let _ = env.exception_clear();
                None
            }
        }
    }

    /// Kotlin's `Rocx.pick(view, accept, multiple)`: the system's picker (D-139).
    fn pick(&self, view: u64, accept: &str, multiple: bool) -> bool {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return false };
        let Ok(mut env) = vm.get_env() else { return false };
        let picked = (|| -> jni::errors::Result<bool> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let accept = env.new_string(accept)?;
            env.call_static_method(
                &class,
                "pick",
                "(JLjava/lang/String;Z)Z",
                &[JValue::Long(view as i64), JValue::Object(&accept), JValue::Bool(multiple as u8)],
            )?
            .z()
        })();
        picked.unwrap_or_else(|_| {
            let _ = env.exception_describe();
            let _ = env.exception_clear();
            false
        })
    }

    /// Kotlin's `Rocx.element(view, tag, event, target, value)`: an app's phone half (D-139).
    fn element(&self, view: u64, tag: &str, event: &str, target: u64, value: &str) {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return };
        let Ok(mut env) = vm.get_env() else { return };
        let told = (|| -> jni::errors::Result<()> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let (tag, event, value) =
                (env.new_string(tag)?, env.new_string(event)?, env.new_string(value)?);
            env.call_static_method(
                &class,
                "element",
                "(JLjava/lang/String;Ljava/lang/String;JLjava/lang/String;)V",
                &[
                    JValue::Long(view as i64),
                    JValue::Object(&tag),
                    JValue::Object(&event),
                    JValue::Long(target as i64),
                    JValue::Object(&value),
                ],
            )?;
            Ok(())
        })();
        if told.is_err() {
            let _ = env.exception_describe();
            let _ = env.exception_clear();
        }
    }

    /// Kotlin's `Rocx.page(hook, event, target, value, submitter, token)`: the app's page halves
    /// (D-141); what they did with an event on its way (0 on, 1 stopped, 2 held).
    fn page(
        &self,
        hook: &str,
        event: &str,
        target: u64,
        value: &str,
        submitter: u64,
        token: u64,
    ) -> u8 {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return 0 };
        let Ok(mut env) = vm.get_env() else { return 0 };
        let said = (|| -> jni::errors::Result<i32> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let (hook, event, value) =
                (env.new_string(hook)?, env.new_string(event)?, env.new_string(value)?);
            env.call_static_method(
                &class,
                "page",
                "(Ljava/lang/String;Ljava/lang/String;JLjava/lang/String;JJ)I",
                &[
                    JValue::Object(&hook),
                    JValue::Object(&event),
                    JValue::Long(target as i64),
                    JValue::Object(&value),
                    JValue::Long(submitter as i64),
                    JValue::Long(token as i64),
                ],
            )?
            .i()
        })();
        match said {
            Ok(said) => said.clamp(0, 2) as u8,
            Err(_) => {
                let _ = env.exception_describe();
                let _ = env.exception_clear();
                0
            }
        }
    }

    /// Kotlin's `Rocx.fetched(token, status, headers, body)`: a request of the shell's answered.
    fn fetched(&self, token: u64, status: u16, headers: &str, body: &[u8]) {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return };
        let Ok(mut env) = vm.get_env() else { return };
        let told = (|| -> jni::errors::Result<()> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let headers = env.new_string(headers)?;
            let body = env.byte_array_from_slice(body)?;
            env.call_static_method(
                &class,
                "fetched",
                "(JILjava/lang/String;[B)V",
                &[
                    JValue::Long(token as i64),
                    JValue::Int(status as i32),
                    JValue::Object(&headers),
                    JValue::Object(&JObject::from(body)),
                ],
            )?;
            Ok(())
        })();
        if told.is_err() {
            let _ = env.exception_describe();
            let _ = env.exception_clear();
        }
    }

    fn scroll(&self) -> (f32, f32) {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return (0.0, 0.0) };
        let Ok(mut env) = vm.get_env() else { return (0.0, 0.0) };
        let at = (|| -> jni::errors::Result<(f32, f32)> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let x = env.call_static_method(&class, "scrollX", "()F", &[])?.f()?;
            let y = env.call_static_method(&class, "scrollY", "()F", &[])?.f()?;
            Ok((x, y))
        })();
        at.unwrap_or_else(|_| {
            let _ = env.exception_clear();
            (0.0, 0.0)
        })
    }

    fn scroll_to(&self, x: f32, y: f32) {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return };
        let Ok(mut env) = vm.get_env() else { return };
        let done = (|| -> jni::errors::Result<()> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            env.call_static_method(
                &class,
                "scrollTo",
                "(FF)V",
                &[JValue::Float(x), JValue::Float(y)],
            )?;
            Ok(())
        })();
        if done.is_err() {
            let _ = env.exception_clear();
        }
    }

    fn open(&self, url: &str) -> bool {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return false };
        let Ok(mut env) = vm.get_env() else { return false };
        let opened = (|| -> jni::errors::Result<bool> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let url = env.new_string(url)?;
            env.call_static_method(
                &class,
                "open",
                "(Ljava/lang/String;)Z",
                &[JValue::Object(&url)],
            )?
            .z()
        })();
        opened.unwrap_or_else(|_| {
            let _ = env.exception_clear();
            false
        })
    }

    fn tab(&self, url: &str) -> bool {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return false };
        let Ok(mut env) = vm.get_env() else { return false };
        let opened = (|| -> jni::errors::Result<bool> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let url = env.new_string(url)?;
            env.call_static_method(&class, "tab", "(Ljava/lang/String;)Z", &[JValue::Object(&url)])?
                .z()
        })();
        opened.unwrap_or_else(|_| {
            let _ = env.exception_clear();
            false
        })
    }

    /// Google's own account sheet (D-150): `Rocx.google`, which shows it when the app was built with
    /// it (its Kotlin, a dex of its own) on Android 14 and later.
    fn google(&self, client_id: &str, nonce: &str) -> bool {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return false };
        let Ok(mut env) = vm.get_env() else { return false };
        let shown = (|| -> jni::errors::Result<bool> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let client_id = env.new_string(client_id)?;
            let nonce = env.new_string(nonce)?;
            env.call_static_method(
                &class,
                "google",
                "(Ljava/lang/String;Ljava/lang/String;)Z",
                &[JValue::Object(&client_id), JValue::Object(&nonce)],
            )?
            .z()
        })();
        shown.unwrap_or_else(|_| {
            let _ = env.exception_clear();
            false
        })
    }

    fn focus(&self, views: &[u64]) -> bool {
        self.views_call("focus", views)
    }

    fn reveal(&self, views: &[u64]) -> bool {
        self.views_call("reveal", views)
    }

    fn log(&self, level: Level, text: &str) {
        let priority = match level {
            Level::Debug => 3,
            Level::Info => 4,
            Level::Warn => 5,
            Level::Error => 6,
        };
        let tag = c"rocx";
        let line = CString::new(text.replace('\0', " ")).unwrap_or_default();
        // SAFETY: C: two NUL-terminated strings, read during the call.
        unsafe { __android_log_write(priority, tag.as_ptr(), line.as_ptr()) };
        ship::line(level, text);
    }
}

impl Android {
    /// Kotlin's `Rocx.<method>(ids)`: the first of these views it has, focused or revealed.
    fn views_call(&self, method: &str, views: &[u64]) -> bool {
        let (Some(vm), Some(rocx)) = (VM.get(), ROCX.get()) else { return false };
        let Ok(mut env) = vm.get_env() else { return false };
        let done = (|| -> jni::errors::Result<bool> {
            let class = JClass::from(env.new_local_ref(rocx.as_obj())?);
            let ids: Vec<jlong> = views.iter().map(|&id| id as jlong).collect();
            let array = env.new_long_array(ids.len() as i32)?;
            env.set_long_array_region(&array, 0, &ids)?;
            env.call_static_method(
                &class,
                method,
                "([J)Z",
                &[JValue::Object(&JObject::from(array))],
            )?
            .z()
        })();
        done.unwrap_or_else(|_| {
            let _ = env.exception_clear();
            false
        })
    }
}

/// The looper's callback, on the main thread: the pipe drained, then what other threads posted.
extern "C" fn woken(fd: c_int, _events: c_int, _data: *mut c_void) -> c_int {
    let mut buffer = [0u8; 64];
    // SAFETY: C: `read` writes at most `buffer.len()` bytes, into `buffer`.
    while unsafe { libc::read(fd, buffer.as_mut_ptr() as *mut c_void, buffer.len()) } > 0 {}
    core::pump();
    1
}

#[unsafe(no_mangle)]
#[allow(clippy::not_unsafe_ptr_arg_deref, reason = "JNI's entry, given its VM by Android's loader")]
pub extern "system" fn JNI_OnLoad(vm: *mut jni::sys::JavaVM, _reserved: *mut c_void) -> jint {
    // SAFETY: Android's loader calls `JNI_OnLoad` with the process's VM, which lives as long as it.
    if let Ok(vm) = unsafe { JavaVM::from_raw(vm) } {
        let _ = VM.set(vm);
    }
    JNI_VERSION_1_6
}

fn text(env: &mut JNIEnv, value: &JString) -> String {
    env.get_string(value).map(String::from).unwrap_or_default()
}

/// What the main thread needs before the app runs: Kotlin's `Rocx` held, and the wake pipe on its
/// looper.
fn prepare(env: &mut JNIEnv, class: &JClass) {
    if ROCX.get().is_none()
        && let Ok(global) = env.new_global_ref(class)
    {
        let _ = ROCX.set(global);
    }
    if WAKE_READ.load(Ordering::Relaxed) < 0 {
        let mut fds = [0 as c_int; 2];
        // SAFETY: C: `pipe` writes two descriptors into `fds`, an array of two.
        if unsafe { libc::pipe(fds.as_mut_ptr()) } == 0 {
            // SAFETY: C: numbers alone, the pipe's own descriptors.
            unsafe {
                libc::fcntl(
                    fds[0],
                    libc::F_SETFL,
                    libc::fcntl(fds[0], libc::F_GETFL) | libc::O_NONBLOCK,
                );
                libc::fcntl(
                    fds[1],
                    libc::F_SETFL,
                    libc::fcntl(fds[1], libc::F_GETFL) | libc::O_NONBLOCK,
                );
            }
            WAKE_READ.store(fds[0], Ordering::Relaxed);
            WAKE_WRITE.store(fds[1], Ordering::Relaxed);
            // SAFETY: C: this thread's looper (`prepare` runs on the main thread, which has one),
            // the pipe's read end, and `woken`, which takes no data (null).
            unsafe {
                ALooper_addFd(
                    ALooper_forThread(),
                    fds[0],
                    ALOOPER_POLL_CALLBACK,
                    ALOOPER_EVENT_INPUT,
                    Some(woken),
                    std::ptr::null_mut(),
                )
            };
        }
    }
}

/// `Rocx.start(module, origin, path)`, on the main thread: the app's Roc (`module`, its wasm: the
/// APK's `assets/rocx/app.wasm`) started; or, when it runs already (the activity made again), its
/// screen sent again, `module` left unread. "" once it runs, else why not.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_start<'local>(
    mut env: JNIEnv<'local>,
    class: JClass,
    module: JByteArray,
    origin: JString,
    path: JString,
) -> JString<'local> {
    prepare(&mut env, &class);
    let (origin, path) = (text(&mut env, &origin), text(&mut env, &path));
    let read = || bytes(&env, &module);
    let ran = core::start(Box::new(Android), read, &origin, &path);
    said(&env, ran)
}

/// `Rocx.reload(module, origin, path)`, on the main thread (the dev client's): the app's Roc as
/// rocx dev built it, started in place of the last build. "" once it runs, else why not. From then
/// on the log goes to the server it came from too.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_reload<'local>(
    mut env: JNIEnv<'local>,
    class: JClass,
    module: JByteArray,
    origin: JString,
    path: JString,
) -> JString<'local> {
    prepare(&mut env, &class);
    let (origin, path) = (text(&mut env, &origin), text(&mut env, &path));
    ship::to(&origin);
    let ran = bytes(&env, &module)
        .and_then(|module| core::restart(Box::new(Android), &module, &origin, &path));
    said(&env, ran)
}

/// `Rocx.started()`: whether an app runs in this process.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_started(
    _env: JNIEnv,
    _class: JClass,
) -> jni::sys::jboolean {
    core::engine::started() as jni::sys::jboolean
}

fn bytes(env: &JNIEnv, given: &JByteArray) -> Result<Vec<u8>, String> {
    if given.is_null() {
        return Err("the APK has no app in it (assets/rocx/app.wasm)".into());
    }
    env.convert_byte_array(given).map_err(|why| format!("the app's module can't be read: {why}"))
}

/// Why something didn't run, for Kotlin: "" when it did.
fn said<'local>(env: &JNIEnv<'local>, ran: Result<(), String>) -> JString<'local> {
    env.new_string(ran.err().unwrap_or_default()).unwrap_or_default()
}

/// `Rocx.log(level, text)`: a line of the Kotlin side's log (Android's priorities: 3 debug, 4
/// info, 5 warn, 6 error), to logcat and, as the engine's, to the dev server.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_log(
    mut env: JNIEnv,
    _class: JClass,
    priority: jint,
    said: JString,
) {
    let said = text(&mut env, &said);
    let level = match priority {
        3 => Level::Debug,
        5 => Level::Warn,
        6 => Level::Error,
        _ => Level::Info,
    };
    Android.log(level, &said);
}

/// The dev client's log, sent to the dev server it loads builds from (`POST /__rocx/dev/log`,
/// which the server logs `from=phone`, so it shows where rocx dev runs, on Wi-Fi as on USB): the
/// lines kept as they come (the last 2,000 at most), a batch every 200 ms, kept for the next try
/// while the server can't be reached (a restart between builds), dropped if it refuses them (a
/// server from before the endpoint).
mod ship {
    use rocx_native::Level;
    use std::io::{Read, Write};
    use std::net::TcpStream;
    use std::sync::{Mutex, Once};
    use std::time::Duration;

    static LINES: Mutex<Vec<(Level, String)>> = Mutex::new(Vec::new());
    static TO: Mutex<String> = Mutex::new(String::new());
    static STARTED: Once = Once::new();
    const KEPT: usize = 2000;

    /// A line for the dev server; nothing in an app, which has none (`to` was never called).
    pub fn line(level: Level, text: &str) {
        if !STARTED.is_completed() {
            return;
        }
        let mut lines = LINES.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        if lines.len() >= KEPT {
            lines.remove(0);
        }
        lines.push((level, text.to_string()));
    }

    /// Where the lines go (the server of the build just loaded), and the sending started.
    pub fn to(origin: &str) {
        *TO.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) =
            origin.trim_end_matches('/').to_string();
        STARTED.call_once(|| {
            std::thread::spawn(send);
        });
    }

    fn send() {
        loop {
            std::thread::sleep(Duration::from_millis(200));
            let origin = TO.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone();
            let batch =
                std::mem::take(&mut *LINES.lock().unwrap_or_else(|poisoned| poisoned.into_inner()));
            if batch.is_empty() {
                continue;
            }
            match post(&origin, &json(&batch)) {
                Sent::Yes | Sent::Refused => {}
                Sent::Unreachable => {
                    let mut lines = LINES.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
                    let newer = std::mem::replace(&mut *lines, batch);
                    lines.extend(newer);
                    let over = lines.len().saturating_sub(KEPT);
                    lines.drain(..over);
                }
            }
        }
    }

    enum Sent {
        Yes,
        Refused,
        Unreachable,
    }

    fn post(origin: &str, body: &str) -> Sent {
        let Some(rest) = origin.strip_prefix("http://") else { return Sent::Refused };
        let authority = rest.split('/').next().unwrap_or(rest);
        let address =
            if authority.contains(':') { authority.to_string() } else { format!("{authority}:80") };
        let Ok(mut stream) = TcpStream::connect(&address) else { return Sent::Unreachable };
        stream.set_read_timeout(Some(Duration::from_secs(5))).ok();
        let request = format!(
            "POST /__rocx/dev/log HTTP/1.1\r\nhost: {authority}\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
            body.len()
        );
        if stream.write_all(request.as_bytes()).is_err() {
            return Sent::Unreachable;
        }
        let mut answer = [0u8; 12];
        match stream.read_exact(&mut answer) {
            Ok(()) if answer.starts_with(b"HTTP/1.1 2") || answer.starts_with(b"HTTP/1.0 2") => {
                Sent::Yes
            }
            Ok(()) => Sent::Refused,
            Err(_) => Sent::Unreachable,
        }
    }

    fn json(lines: &[(Level, String)]) -> String {
        let mut out = String::from("[");
        for (at, (level, text)) in lines.iter().enumerate() {
            if at > 0 {
                out.push(',');
            }
            let level = match level {
                Level::Debug => "D",
                Level::Info => "I",
                Level::Warn => "W",
                Level::Error => "E",
            };
            out.push_str(&format!("{{\"level\":\"{level}\",\"text\":"));
            rocx_native::json::quote(text, &mut out);
            out.push('}');
        }
        out.push(']');
        out
    }
}

/// `Rocx.fingerprint()`: the platform this dev client runs apps for (core/build.rs), and the Roc
/// compiler, which a build's must match.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_fingerprint<'local>(
    env: JNIEnv<'local>,
    _class: JClass,
) -> JString<'local> {
    env.new_string(format!("{} {}", core::FINGERPRINT, core::ROC_VERSION)).unwrap_or_default()
}

/// `Rocx.viewport(width, height)`: the screen's size in dp, less its system bars (D-137), at start
/// and whenever it changes.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_viewport(
    _env: JNIEnv,
    _class: JClass,
    width: jni::sys::jfloat,
    height: jni::sys::jfloat,
) {
    core::viewport(width, height);
}

/// `Rocx.files(dir)`, on the main thread before the app starts: where what outlives the process is
/// kept (the app's files dir: the cookie jar, D-138), and the app's context, for Android's
/// certificate check (D-165: rustls-platform-verifier's JNI half, whose Kotlin the context's class
/// loader finds in the APK).
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_files(
    mut env: JNIEnv,
    _class: JClass,
    dir: JString,
    context: JObject,
) {
    let dir = text(&mut env, &dir);
    core::shell(Box::new(Android));
    core::files(&dir);
    #[cfg(target_os = "android")]
    if !core::tls::android::context(&mut env, context) {
        Android.log(
            Level::Error,
            "rocx: Android's certificate check couldn't be set up: https:// requests will fail",
        );
    }
    #[cfg(not(target_os = "android"))]
    let _ = context;
}

/// `Rocx.trust(pem)`, on the main thread before the app starts: the certificate authorities the app
/// was built to trust beside the phone's (D-165: rocx build's `--trust`, the APK's
/// `assets/rocx/trust.pem`). False when it holds none.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_trust(
    env: JNIEnv,
    _class: JClass,
    pem: JByteArray,
) -> jni::sys::jboolean {
    let pem =
        if pem.is_null() { Vec::new() } else { env.convert_byte_array(&pem).unwrap_or_default() };
    match core::tls::trust(&pem) {
        Ok(count) => {
            Android.log(Level::Info, &format!("rocx: trusting {count} certificate authorit{} of the app's own beside the phone's", if count == 1 { "y" } else { "ies" }));
            1
        }
        Err(why) => {
            Android.log(Level::Error, &format!("rocx: the app's trust.pem: {why}"));
            0
        }
    }
}

/// `Rocx.sheet(name, table)`, on the main thread before the app starts: one of the app's stylesheets
/// compiled at build time (D-156, the APK's `assets/rocx/<name>.rcss`), read from then on in place
/// of fetching and parsing `<name>`. False for a table this host can't read.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_sheet(
    mut env: JNIEnv,
    _class: JClass,
    name: JString,
    table: JByteArray,
) -> jni::sys::jboolean {
    let name = text(&mut env, &name);
    let table = if table.is_null() {
        Vec::new()
    } else {
        env.convert_byte_array(&table).unwrap_or_default()
    };
    core::native::add_table(&name, table) as jni::sys::jboolean
}

/// `Rocx.back()`, on the main thread: Android's back (the button, the gesture), the app's history's
/// entry before (D-138). False at the first: the activity finishes.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_back(
    _env: JNIEnv,
    _class: JClass,
) -> jni::sys::jboolean {
    core::back() as jni::sys::jboolean
}

/// `Rocx.send(id, name, value)`: an event on a view, on the main thread.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_send(
    mut env: JNIEnv,
    _class: JClass,
    id: jlong,
    name: JString,
    value: JString,
) {
    let (name, value) = (text(&mut env, &name), text(&mut env, &value));
    core::event(id as u64, &name, &value);
}

/// `Rocx.tick(frameTimeNanos)`: a frame of the display (D-142, Choreographer's clock); whether more
/// are wanted.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_tick(
    _env: JNIEnv,
    _class: JClass,
    nanos: jlong,
) -> jni::sys::jboolean {
    core::tick(nanos as f64 / 1_000_000.0) as jni::sys::jboolean
}

/// `Rocx.key(id, name, value)`: a hardware keyboard's key (D-142), `keydown` or `keyup`, on view `id`'s
/// element (0: the focused one, else the body); whether a handler took it.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_key(
    mut env: JNIEnv,
    _class: JClass,
    id: jlong,
    name: JString,
    value: JString,
) -> jni::sys::jboolean {
    let (name, value) = (text(&mut env, &name), text(&mut env, &value));
    core::key(id as u64, &name, &value) as jni::sys::jboolean
}

/// `Rocx.ask(what, arg)`: what the shell asks the host (D-139), on the main thread: a URL's
/// cookies, an element's attribute, a file input's files (`core::ask`).
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_ask<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass,
    what: JString,
    arg: JString,
) -> JString<'local> {
    let (what, arg) = (text(&mut env, &what), text(&mut env, &arg));
    env.new_string(core::ask(&what, &arg)).unwrap_or_default()
}

/// `Rocx.fetch(token, method, url, headers, body)`: a request of the shell's (D-139: an element's
/// phone half sending a file), with the app's cookies; answered by `Rocx.fetched(token, …)`.
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_rocx_phone_Rocx_fetch(
    mut env: JNIEnv,
    _class: JClass,
    token: jlong,
    method: JString,
    url: JString,
    headers: JString,
    body: JByteArray,
) {
    let (method, url, headers) =
        (text(&mut env, &method), text(&mut env, &url), text(&mut env, &headers));
    let body =
        if body.is_null() { Vec::new() } else { env.convert_byte_array(&body).unwrap_or_default() };
    core::fetch(token as u64, &method, &url, &headers, body);
}
