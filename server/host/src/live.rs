//! `Live` (`server/platform/Live.roc`): topics, which carry messages to every call listening, and
//! rooms, which count who is in them, all in the server's memory (one server, so no broker).

use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};
use tokio::sync::broadcast;

/// A message on a topic.
#[derive(Clone, Debug)]
pub struct Message {
    pub topic: String,
    pub text: String,
}

/// Each topic's channel; a listener lagging this far behind misses the oldest.
const BACKLOG: usize = 256;

fn topics() -> &'static Mutex<HashMap<String, broadcast::Sender<Message>>> {
    static TOPICS: OnceLock<Mutex<HashMap<String, broadcast::Sender<Message>>>> = OnceLock::new();
    TOPICS.get_or_init(Default::default)
}

fn rooms() -> &'static Mutex<HashMap<String, u64>> {
    static ROOMS: OnceLock<Mutex<HashMap<String, u64>>> = OnceLock::new();
    ROOMS.get_or_init(Default::default)
}

/// `then`, given `topic`'s channel, under the topics' lock. A topic nobody listens to any more is
/// forgotten whenever a topic is used, so a new topic's channel, which has no listener yet, is
/// subscribed to before the lock is let go of (`listen`): forgotten in between, by another thread's
/// use of any topic, its listener would hear nothing published after.
fn channel<T>(topic: &str, then: impl FnOnce(&broadcast::Sender<Message>) -> T) -> T {
    let mut topics = topics().lock().unwrap();
    topics.retain(|_, sender| sender.receiver_count() > 0);
    then(topics.entry(topic.to_string()).or_insert_with(|| broadcast::channel(BACKLOG).0))
}

/// Sends `text` to everyone listening to `topic` (no one, perhaps).
pub fn publish(topic: &str, text: &str) {
    channel(topic, |sender| {
        let _ = sender.send(Message { topic: topic.to_string(), text: text.to_string() });
    });
}

/// A way to hear what is published on `topic` from now on.
pub fn listen(topic: &str) -> broadcast::Receiver<Message> {
    channel(topic, broadcast::Sender::subscribe)
}

/// One more in `room`; those listening hear `join`.
pub fn join(room: &str) {
    *rooms().lock().unwrap().entry(room.to_string()).or_insert(0) += 1;
    publish(room, "join");
}

/// One fewer in `room`; those listening hear `leave`.
pub fn leave(room: &str) {
    {
        let mut rooms = rooms().lock().unwrap();
        if let Some(count) = rooms.get_mut(room) {
            *count = count.saturating_sub(1);
            if *count == 0 {
                rooms.remove(room);
            }
        }
    }
    publish(room, "leave");
}

pub fn count(room: &str) -> u64 {
    rooms().lock().unwrap().get(room).copied().unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Listening and publishing on eight threads at once, each on topics of its own: each listener
    /// hears what is published on its topic after it listened. While a new topic's channel had no
    /// listener yet, another thread's use of any topic forgot it, and what was published went to a
    /// channel made again, unheard (within a few rounds, every time, before `listen` subscribed
    /// under the lock).
    #[test]
    fn a_listener_hears_what_is_published_after_it_listens_while_other_topics_come_and_go() {
        let threads: Vec<_> = (0..8)
            .map(|thread| {
                std::thread::spawn(move || {
                    for n in 0..2_000 {
                        let topic = format!("test-{thread}-{n}");
                        let mut heard = listen(&topic);
                        publish(&topic, "hi");
                        assert_eq!(
                            heard.try_recv().map(|message| message.text).ok().as_deref(),
                            Some("hi"),
                            "{topic}, after {n} heard"
                        );
                    }
                })
            })
            .collect();
        for thread in threads {
            thread.join().unwrap();
        }
    }
}
