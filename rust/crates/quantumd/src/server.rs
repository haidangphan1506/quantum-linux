//! Conexiones: un hilo que lee y otro que escribe por cliente.

use crate::hub::{Client, Hub};
use quantum_core::proto::{self, Code, Error, Reply, Request};
use std::io::{self, BufRead, BufReader, Read, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::mpsc::sync_channel;
use std::sync::Arc;
use std::thread;
use std::time::Duration;

const MAX_CLIENTS: usize = 64;
const MAX_CALLS: usize = 16; // a la vez, por cliente
const QUEUE: usize = 256; // líneas pendientes de un cliente antes de cortarle

static CLIENTS: AtomicUsize = AtomicUsize::new(0);
static NEXT_ID: AtomicU64 = AtomicU64::new(1);

pub fn serve(listener: &UnixListener, hub: &Arc<Hub>) {
    for stream in listener.incoming() {
        let Ok(mut stream) = stream else {
            thread::sleep(Duration::from_millis(100)); // p. ej. sin descriptores libres
            continue;
        };
        if CLIENTS.fetch_add(1, Ordering::SeqCst) >= MAX_CLIENTS {
            CLIENTS.fetch_sub(1, Ordering::SeqCst);
            let busy = Error::new(Code::Busy, "demasiados clientes");
            let _ = stream.write_all(proto::encode(&Reply::Error(busy)).as_bytes());
            continue;
        }
        let hub = hub.clone();
        thread::spawn(move || {
            if let Err(e) = handle(stream, &hub) {
                eprintln!("quantumd: cliente: {e}");
            }
            CLIENTS.fetch_sub(1, Ordering::SeqCst);
        });
    }
}

fn handle(stream: UnixStream, hub: &Arc<Hub>) -> io::Result<()> {
    let (tx, rx) = sync_channel::<Arc<str>>(QUEUE);
    let mut writer = stream.try_clone()?;
    let mut reader = BufReader::new(stream.try_clone()?);
    let client =
        Arc::new(Client { id: NEXT_ID.fetch_add(1, Ordering::SeqCst), tx, stream, calls: AtomicUsize::new(0) });
    // termina cuando ya nadie tiene el cliente (y por tanto `tx`) o se corta la conexión
    let writing = thread::spawn(move || {
        for line in rx {
            if writer.write_all(line.as_bytes()).is_err() {
                break;
            }
        }
    });
    client.send(&Reply::Hello { server: env!("CARGO_PKG_VERSION").into() });

    let mut line = Vec::new();
    loop {
        line.clear();
        let read = (&mut reader).take(proto::MAX_REQUEST as u64 + 1).read_until(b'\n', &mut line);
        if !matches!(read, Ok(n) if n > 0) {
            break;
        }
        if line.len() > proto::MAX_REQUEST {
            client.send(&Reply::Error(Error::new(Code::BadRequest, "petición demasiado larga")));
            break;
        }
        if let Err(e) = proto::decode_request(&line).and_then(|r| execute(r, &client, hub)) {
            client.send(&Reply::Error(e));
        }
    }
    hub.drop_client(client.id);
    drop(client);
    let _ = writing.join();
    Ok(())
}

fn execute(request: Request, client: &Arc<Client>, hub: &Arc<Hub>) -> Result<(), Error> {
    match request {
        Request::Subscribe { topic } => hub.subscribe(&topic, client),
        Request::Unsubscribe { topic } => hub.unsubscribe(&topic, client.id),
        Request::Call { id, topic, method, params } => {
            if client.calls.fetch_add(1, Ordering::SeqCst) >= MAX_CALLS {
                client.calls.fetch_sub(1, Ordering::SeqCst);
                return Err(Error::new(Code::Busy, "demasiadas llamadas a la vez").id(id).topic(&topic));
            }
            // en otro hilo: una llamada lenta no retrasa el resto de la conexión
            let (client, hub) = (client.clone(), hub.clone());
            thread::spawn(move || {
                client.send(&match hub.call(&topic, &method, &params) {
                    Ok(data) => Reply::Result { id, data },
                    Err(e) => Reply::Error(e.id(id).topic(&topic)),
                });
                client.calls.fetch_sub(1, Ordering::SeqCst);
            });
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::hub::{Feed, Module};
    use serde_json::{json, Value};
    use std::sync::atomic::AtomicBool;

    /// Cuenta cada 10 ms; dice si está corriendo y cuántas veces arrancó.
    #[derive(Default)]
    struct Probe {
        running: AtomicBool,
        starts: AtomicUsize,
    }

    struct Counter(Arc<Probe>);

    impl Module for Counter {
        fn topic(&self) -> &'static str {
            "counter"
        }
        fn run(&self, feed: &Feed) {
            self.0.starts.fetch_add(1, Ordering::SeqCst);
            self.0.running.store(true, Ordering::SeqCst);
            let mut n = 0;
            loop {
                feed.publish(json!(n / 3)); // dos de cada tres no cambian
                n += 1;
                if !feed.wait(Duration::from_millis(10)) {
                    break;
                }
            }
            self.0.running.store(false, Ordering::SeqCst);
        }
        fn call(&self, method: &str, params: &Value) -> Result<Value, Error> {
            match method {
                "echo" => Ok(params.clone()),
                "slow" => {
                    thread::sleep(Duration::from_millis(300));
                    Ok(Value::Null)
                }
                "panic" => panic!("prueba"),
                _ => Err(Error::new(Code::UnknownMethod, method)),
            }
        }
    }

    struct Broken;

    impl Module for Broken {
        fn topic(&self) -> &'static str {
            "broken"
        }
        fn run(&self, _: &Feed) {
            panic!("prueba");
        }
    }

    struct Conn(BufReader<UnixStream>);

    impl Conn {
        fn raw(&mut self, s: &str) {
            self.0.get_mut().write_all(s.as_bytes()).unwrap();
        }
        fn send(&mut self, r: &Request) {
            self.raw(&proto::encode(r));
        }
        fn next(&mut self) -> Reply {
            let mut line = Vec::new();
            self.0.read_until(b'\n', &mut line).unwrap();
            proto::decode_reply(&line).unwrap()
        }
        fn error(&mut self) -> Error {
            match self.next() {
                Reply::Error(e) => e,
                r => panic!("se esperaba un error: {r:?}"),
            }
        }
        fn subscribe(&mut self, topic: &str) {
            self.send(&Request::Subscribe { topic: topic.into() });
        }
        fn call(&mut self, id: u64, method: &str, params: Value) {
            self.send(&Request::Call { id, topic: "counter".into(), method: method.into(), params });
        }
    }

    struct Server {
        path: std::path::PathBuf,
        hub: Arc<Hub>,
        probe: Arc<Probe>,
    }

    impl Server {
        fn start(name: &str) -> Self {
            let path = std::env::temp_dir().join(format!("quantumd-{name}-{}.sock", std::process::id()));
            let _ = std::fs::remove_file(&path);
            let listener = UnixListener::bind(&path).unwrap();
            let probe = Arc::new(Probe::default());
            let mut hub = Hub::default();
            hub.add(Box::new(Counter(probe.clone())));
            hub.add(Box::new(Broken));
            let hub = Arc::new(hub);
            let shared = hub.clone();
            thread::spawn(move || serve(&listener, &shared));
            Server { path, hub, probe }
        }
        fn connect(&self) -> Conn {
            let s = UnixStream::connect(&self.path).unwrap();
            s.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            let mut c = Conn(BufReader::new(s));
            assert!(matches!(c.next(), Reply::Hello { .. }));
            c
        }
        fn wait_running(&self, on: bool) {
            for _ in 0..500 {
                if self.probe.running.load(Ordering::SeqCst) == on {
                    return;
                }
                thread::sleep(Duration::from_millis(10));
            }
            panic!("running != {on}");
        }
    }

    impl Drop for Server {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.path);
        }
    }

    fn number(r: Reply) -> i64 {
        match r {
            Reply::Event { topic, data } if topic == "counter" => data.as_i64().unwrap(),
            r => panic!("se esperaba un evento: {r:?}"),
        }
    }

    #[test]
    fn module_lives_while_someone_listens() {
        let s = Server::start("life");
        let (mut a, mut b) = (s.connect(), s.connect());
        assert_eq!(s.probe.starts.load(Ordering::SeqCst), 0);
        a.subscribe("counter");
        assert_eq!(number(a.next()), 0);
        assert_eq!(number(a.next()), 1); // solo cambios, sin repetidos
        b.subscribe("counter");
        let first = number(b.next()); // estado completo al llegar
        assert!(first >= 1);
        assert_eq!(number(b.next()), first + 1);
        assert_eq!(s.probe.starts.load(Ordering::SeqCst), 1);

        a.send(&Request::Unsubscribe { topic: "counter".into() });
        assert!(number(b.next()) > first);
        s.wait_running(true);
        drop(b); // se va sin despedirse
        s.wait_running(false);

        // al volver empieza de cero, sin restos del estado anterior
        let mut c = s.connect();
        c.subscribe("counter");
        assert_eq!(number(c.next()), 0);
        assert_eq!(s.probe.starts.load(Ordering::SeqCst), 2);
        assert!(s.hub.stop(Duration::from_secs(2)));
        s.wait_running(false);
    }

    #[test]
    fn calls_and_errors() {
        let s = Server::start("calls");
        let mut c = s.connect();
        c.call(1, "slow", Value::Null);
        c.call(2, "echo", json!({"a": [1, "é"]}));
        assert_eq!(c.next(), Reply::Result { id: 2, data: json!({"a": [1, "é"]}) }); // no espera a la lenta
        assert_eq!(c.next(), Reply::Result { id: 1, data: Value::Null });
        c.call(3, "nada", Value::Null);
        assert_eq!(c.error(), Error::new(Code::UnknownMethod, "nada").id(3).topic("counter"));
        c.call(4, "panic", Value::Null);
        let e = c.error();
        assert_eq!((e.code, e.id), (Code::Failed, Some(4)));
        c.subscribe("nada");
        assert_eq!(c.error().code, Code::UnknownTopic);
        c.raw("basura\n");
        assert_eq!(c.error().code, Code::BadRequest);
        c.subscribe("broken");
        let e = c.error();
        assert_eq!((e.code, e.topic.as_deref()), (Code::Stopped, Some("broken")));
        for id in 0..=MAX_CALLS as u64 {
            c.call(id, "slow", Value::Null);
        }
        let e = c.error();
        assert_eq!((e.code, e.id), (Code::Busy, Some(MAX_CALLS as u64)));
        // la conexión sigue viva después de todo
        for _ in 0..MAX_CALLS {
            assert!(matches!(c.next(), Reply::Result { .. }));
        }
    }

    #[test]
    fn oversized_request_closes() {
        let s = Server::start("big");
        let mut c = s.connect();
        c.raw(&"x".repeat(proto::MAX_REQUEST + 1));
        assert_eq!(c.error().code, Code::BadRequest);
        let mut rest = Vec::new();
        assert_eq!(c.0.read_until(b'\n', &mut rest).unwrap_or(0), 0);
    }

    #[test]
    fn client_that_does_not_read_is_dropped() {
        let s = Server::start("stuck");
        let (mut stuck, mut good) = (s.connect(), s.connect());
        let big = "x".repeat(200_000);
        for id in 0..2000 {
            let line = proto::encode(&Request::Call {
                id,
                topic: "counter".into(),
                method: "echo".into(),
                params: json!(big),
            });
            // o falla al cortarse, o se llena el búfer: basta con que no afecte a los demás
            stuck.0.get_mut().set_write_timeout(Some(Duration::from_millis(200))).unwrap();
            if stuck.0.get_mut().write_all(line.as_bytes()).is_err() {
                break;
            }
        }
        good.call(1, "echo", json!(1));
        assert_eq!(good.next(), Reply::Result { id: 1, data: json!(1) });
    }
}
