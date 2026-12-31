//! Temas, suscriptores y vida de los módulos: un módulo solo corre mientras alguien lo escucha.

use quantum_core::proto::{self, Code, Error, Reply};
use serde_json::Value;
use std::collections::BTreeMap;
use std::net::Shutdown;
use std::os::unix::net::UnixStream;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc::SyncSender;
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

pub trait Module: Send + Sync {
    fn topic(&self) -> &'static str;

    /// Publica el estado hasta que `feed` diga que pare. Corre en su propio hilo, desde el
    /// primer suscriptor hasta que se va el último.
    fn run(&self, feed: &Feed);

    /// Funciona también sin suscriptores.
    fn call(&self, method: &str, _params: &Value) -> Result<Value, Error> {
        Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}")))
    }
}

pub struct Client {
    pub id: u64,
    pub tx: SyncSender<Arc<str>>,
    pub stream: UnixStream,
    pub calls: AtomicUsize,
}

impl Client {
    /// Nunca espera: a un cliente que no lee se le corta la conexión.
    fn push(&self, line: Arc<str>) {
        if self.tx.try_send(line).is_err() {
            let _ = self.stream.shutdown(Shutdown::Both);
        }
    }

    pub fn send(&self, reply: &Reply) {
        self.push(proto::encode(reply).into());
    }
}

#[derive(Default)]
struct State {
    subs: BTreeMap<u64, Arc<Client>>,
    /// Cambia cada vez que el módulo arranca o para; un hilo con otro número ya no cuenta.
    run: u64,
    running: bool,
    last: Option<(Value, Arc<str>)>,
}

struct Topic {
    module: Box<dyn Module>,
    state: Mutex<State>,
    changed: Condvar,
}

impl Topic {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn stop(&self, st: &mut State) {
        st.run += 1;
        st.running = false;
        st.last = None;
        self.changed.notify_all();
    }
}

/// Lo que ve un módulo mientras corre.
pub struct Feed {
    topic: Arc<Topic>,
    run: u64,
}

impl Feed {
    /// Estado completo; solo se envía si cambió.
    pub fn publish(&self, data: Value) {
        let mut st = self.topic.lock();
        if st.run != self.run || st.last.as_ref().is_some_and(|(v, _)| *v == data) {
            return;
        }
        let event = Reply::Event { topic: self.topic.module.topic().into(), data };
        let line: Arc<str> = proto::encode(&event).into();
        for c in st.subs.values() {
            c.push(line.clone());
        }
        if let Reply::Event { data, .. } = event {
            st.last = Some((data, line));
        }
    }

    /// Espera `time`; false en cuanto el módulo tiene que parar.
    pub fn wait(&self, time: Duration) -> bool {
        let st = self.topic.lock();
        let (st, _) = self
            .topic
            .changed
            .wait_timeout_while(st, time, |st| st.run == self.run)
            .unwrap_or_else(PoisonError::into_inner);
        st.run == self.run
    }
}

#[derive(Default)]
pub struct Hub {
    topics: BTreeMap<&'static str, Arc<Topic>>,
    threads: Arc<AtomicUsize>,
}

impl Hub {
    pub fn add(&mut self, module: Box<dyn Module>) {
        let topic = Topic { module, state: Mutex::default(), changed: Condvar::new() };
        self.topics.insert(topic.module.topic(), Arc::new(topic));
    }

    fn topic(&self, name: &str) -> Result<&Arc<Topic>, Error> {
        self.topics
            .get(name)
            .ok_or_else(|| Error::new(Code::UnknownTopic, format!("no existe el tema {name}")).topic(name))
    }

    pub fn subscribe(&self, name: &str, client: &Arc<Client>) -> Result<(), Error> {
        let topic = self.topic(name)?;
        let mut st = topic.lock();
        if st.subs.insert(client.id, client.clone()).is_some() {
            return Ok(());
        }
        if st.running {
            if let Some((_, line)) = &st.last {
                client.push(line.clone());
            }
            return Ok(());
        }
        st.run += 1;
        st.running = true;
        let feed = Feed { topic: topic.clone(), run: st.run };
        let threads = self.threads.clone();
        threads.fetch_add(1, Ordering::SeqCst);
        thread::spawn(move || {
            let result = catch_unwind(AssertUnwindSafe(|| feed.topic.module.run(&feed)));
            let mut st = feed.topic.lock();
            if st.run == feed.run {
                // terminó por su cuenta: quien quiera seguir se suscribe otra vez
                let message = if result.is_err() { "el módulo falló" } else { "el módulo terminó" };
                let name = feed.topic.module.topic();
                for c in std::mem::take(&mut st.subs).values() {
                    c.send(&Reply::Error(Error::new(Code::Stopped, message).topic(name)));
                }
                feed.topic.stop(&mut st);
            }
            drop(st);
            // lo que ocupaba el módulo vuelve al sistema mientras nadie lo use
            unsafe { libc::malloc_trim(0) };
            threads.fetch_sub(1, Ordering::SeqCst);
        });
        Ok(())
    }

    pub fn unsubscribe(&self, name: &str, client: u64) -> Result<(), Error> {
        let topic = self.topic(name)?;
        let mut st = topic.lock();
        if st.subs.remove(&client).is_some() && st.subs.is_empty() {
            topic.stop(&mut st);
        }
        Ok(())
    }

    pub fn call(&self, name: &str, method: &str, params: &Value) -> Result<Value, Error> {
        let module = &self.topic(name)?.module;
        catch_unwind(AssertUnwindSafe(|| module.call(method, params)))
            .unwrap_or_else(|_| Err(Error::new(Code::Failed, "el módulo falló")))
    }

    pub fn drop_client(&self, client: u64) {
        for name in self.topics.keys() {
            let _ = self.unsubscribe(name, client);
        }
    }

    /// Para todos los módulos y espera a que terminen, como mucho `limit`.
    pub fn stop(&self, limit: Duration) -> bool {
        for topic in self.topics.values() {
            topic.stop(&mut topic.lock());
        }
        let deadline = Instant::now() + limit;
        while self.threads.load(Ordering::SeqCst) > 0 {
            if Instant::now() >= deadline {
                return false;
            }
            thread::sleep(Duration::from_millis(5));
        }
        true
    }
}
