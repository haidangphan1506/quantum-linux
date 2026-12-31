//! Temas que solo leen y publican: cada uno es una función que corre hasta que se le dice basta.

use crate::hub::{Feed, Module};
use quantum_claude::{agenthq, claude_usage};
use quantum_core::Sink;
use quantum_system::sysinfo;
use serde_json::Value;
use std::time::Duration;

pub struct Reader {
    topic: &'static str,
    watch: fn(&mut dyn Sink),
}

pub const ALL: [Reader; 4] = [
    Reader { topic: "claude-usage", watch: claude_usage::watch },
    Reader { topic: "agenthq", watch: |sink| agenthq::watch(sink, agenthq::INTERVAL) },
    Reader { topic: "sysinfo", watch: sysinfo::watch },
    Reader { topic: "sysinfo-detail", watch: sysinfo::watch_detail },
];

impl Module for Reader {
    fn topic(&self) -> &'static str {
        self.topic
    }

    fn run(&self, feed: &Feed) {
        (self.watch)(&mut Out(feed));
    }
}

struct Out<'a>(&'a Feed);

impl Sink for Out<'_> {
    fn publish(&mut self, data: Value) {
        self.0.publish(data);
    }

    fn wait(&mut self, time: Duration) -> bool {
        self.0.wait(time)
    }
}
