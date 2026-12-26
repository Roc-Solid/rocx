//! packages/device's lists (`Storage.list`, D-271) on an Apple device and in the tests' runner: the
//! answers to `storage.list.*`, kept in SQLite, the system's own on Apple's (`-lsqlite3`), so an app
//! grows by the calls alone. Android's are the shell's (`Items.kt`), in the SQLite Android has.
//!
//! One table holds every list of every app, a row an item, its value the JSON the app wrote: nobody
//! writes SQL or a migration for it, and an item's shape is the app's matter, read in Roc.

use crate::json::{Value, quote};
use rusqlite::{Connection, OptionalExtension, Result, params};
use std::path::Path;

/// `at` is an item's place in its list, 1 for the first put: kept when the item is put again.
const TABLE: &str = "
CREATE TABLE IF NOT EXISTS items (
    list TEXT NOT NULL, id TEXT NOT NULL, at INTEGER NOT NULL, value TEXT NOT NULL,
    PRIMARY KEY (list, id)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS items_at ON items (list, at);
";

pub struct Items {
    db: Connection,
}

impl Items {
    /// The lists kept in the file at `path`, made when it isn't there, its folder too.
    pub fn open(path: &Path) -> std::result::Result<Items, String> {
        if let Some(folder) = path.parent() {
            std::fs::create_dir_all(folder).map_err(|why| why.to_string())?;
        }
        Connection::open(path).and_then(Items::of).map_err(|why| why.to_string())
    }

    /// Lists kept for the run alone.
    pub fn in_memory() -> std::result::Result<Items, String> {
        Connection::open_in_memory().and_then(Items::of).map_err(|why| why.to_string())
    }

    fn of(db: Connection) -> Result<Items> {
        db.execute_batch(TABLE)?;
        Ok(Items { db })
    }

    /// The answer to `name` (`storage.list.put`…) with `arg`, as JSON; None for another name, and,
    /// logged, for one SQLite failed, which leaves the question unanswered.
    pub fn ask(&self, name: &str, arg: &Value) -> Option<String> {
        let text =
            |field: &str| arg.get(field).and_then(|value| value.as_str()).unwrap_or_default();
        let number = |field: &str| {
            let given = arg.get(field).and_then(|value| value.as_u64()).unwrap_or_default();
            i64::try_from(given).unwrap_or(i64::MAX)
        };
        let list = text("list");
        let answered = match name.strip_prefix("storage.list.")? {
            "put" => self.put(list, text("id"), text("value")).map(|()| "true".to_string()),
            "remove" => self.remove(list, text("id")).map(|()| "true".to_string()),
            "get" => self.get(list, text("id")).map(|value| {
                let mut said = String::new();
                quote(&value.unwrap_or_default(), &mut said);
                said
            }),
            "count" => self.count(list).map(|count| count.to_string()),
            "latest" => self.latest(list, number("limit"), number("before")),
            _ => return None,
        };
        answered
            .map_err(|why| crate::log(crate::Level::Error, &format!("{name} {list}: {why}")))
            .ok()
    }

    fn put(&self, list: &str, id: &str, value: &str) -> Result<()> {
        self.db.execute(
            "INSERT INTO items (list, id, at, value)
             VALUES (?1, ?2, (SELECT COALESCE(MAX(at), 0) + 1 FROM items WHERE list = ?1), ?3)
             ON CONFLICT (list, id) DO UPDATE SET value = excluded.value",
            params![list, id, value],
        )?;
        Ok(())
    }

    fn remove(&self, list: &str, id: &str) -> Result<()> {
        self.db.execute("DELETE FROM items WHERE list = ?1 AND id = ?2", params![list, id])?;
        Ok(())
    }

    fn get(&self, list: &str, id: &str) -> Result<Option<String>> {
        self.db
            .query_row("SELECT value FROM items WHERE list = ?1 AND id = ?2", [list, id], |row| {
                row.get(0)
            })
            .optional()
    }

    fn count(&self, list: &str) -> Result<i64> {
        self.db.query_row("SELECT COUNT(*) FROM items WHERE list = ?1", [list], |row| row.get(0))
    }

    /// `[{ id, at, value }]`, the last put first: `limit` at most, before the place `before` (0: from
    /// the newest).
    fn latest(&self, list: &str, limit: i64, before: i64) -> Result<String> {
        let mut found = self.db.prepare_cached(
            "SELECT id, at, value FROM items WHERE list = ?1 AND (?2 = 0 OR at < ?2)
             ORDER BY at DESC LIMIT ?3",
        )?;
        let mut rows = found.query(params![list, before, limit])?;
        let mut said = String::from("[");
        while let Some(row) = rows.next()? {
            if said.len() > 1 {
                said.push(',');
            }
            said.push_str("{\"id\":");
            quote(&row.get::<_, String>(0)?, &mut said);
            said.push_str(&format!(",\"at\":{},\"value\":", row.get::<_, i64>(1)?));
            quote(&row.get::<_, String>(2)?, &mut said);
            said.push('}');
        }
        said.push(']');
        Ok(said)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn asked(items: &Items, name: &str, arg: &str) -> String {
        items.ask(name, &crate::json::parse(arg).unwrap()).unwrap()
    }

    #[test]
    fn a_list_gives_its_items_newest_first_a_page_at_a_time() {
        let items = Items::in_memory().unwrap();
        for id in ["a", "b", "c"] {
            let arg = format!(r#"{{"list":"games","id":"{id}","value":"{{\"n\":\"{id}\"}}"}}"#);
            assert_eq!(asked(&items, "storage.list.put", &arg), "true");
        }
        asked(&items, "storage.list.put", r#"{"list":"other","id":"a","value":"0"}"#);
        // Put again: its value is the new one, its place the one it had.
        asked(&items, "storage.list.put", r#"{"list":"games","id":"a","value":"1"}"#);
        assert_eq!(
            asked(&items, "storage.list.latest", r#"{"list":"games","limit":2,"before":0}"#),
            r#"[{"id":"c","at":3,"value":"{\"n\":\"c\"}"},{"id":"b","at":2,"value":"{\"n\":\"b\"}"}]"#
        );
        // The page after goes on from a place, whether or not the item there is still kept.
        asked(&items, "storage.list.remove", r#"{"list":"games","id":"b"}"#);
        assert_eq!(
            asked(&items, "storage.list.latest", r#"{"list":"games","limit":2,"before":2}"#),
            r#"[{"id":"a","at":1,"value":"1"}]"#
        );
        assert_eq!(asked(&items, "storage.list.count", r#"{"list":"games"}"#), "2");
        assert_eq!(asked(&items, "storage.list.get", r#"{"list":"other","id":"a"}"#), "\"0\"");
        assert_eq!(asked(&items, "storage.list.get", r#"{"list":"games","id":"b"}"#), "\"\"");
        assert!(items.ask("storage.get", &crate::json::parse("{}").unwrap()).is_none());
    }

    #[test]
    fn a_list_is_there_when_its_file_is_opened_again() {
        let folder = std::env::temp_dir().join(format!("rocx-items-{}", std::process::id()));
        let path = folder.join("made").join("storage.db");
        let put = r#"{"list":"games","id":"it's","value":"\"ź\""}"#;
        asked(&Items::open(&path).unwrap(), "storage.list.put", put);
        let again = Items::open(&path).unwrap();
        let kept = asked(&again, "storage.list.get", r#"{"list":"games","id":"it's"}"#);
        assert_eq!(kept, r#""\"ź\"""#);
        drop(again);
        std::fs::remove_dir_all(folder).unwrap();
    }
}
