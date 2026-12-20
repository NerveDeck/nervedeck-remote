//! The phone's side of the device link: `nervedeck-link-client`, handed to Dart as one ordered
//! stream per connection attempt. The images of a view always reach Dart before the view that
//! names them. Reconnecting, pairing choices and everything shown are Dart's.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use nervedeck_link_client::noise::StaticKey;
use nervedeck_link_client::protocol::Command;
use nervedeck_link_client::{Announce, Asset, ConnectError, ConnectOptions, Link, Socket, SocketError, Wire};
use serde_json::Value;
use tokio::net::TcpStream;
use tokio::runtime::Runtime;
use tokio::sync::broadcast::error::{RecvError, TryRecvError};
use tokio::sync::{broadcast, mpsc};
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};

use crate::frb_generated::StreamSink;

/// `kind`:
///   `pairing`   text = the 6-digit code to compare (empty when the PC sends none)
///   `approved`  text = the PC's public key (base64), to pin
///   `asset`     text = image id, bytes = the image
///   `event`     text = `{"event","payload"}` as the PC pushed it
///   `answer`    id = the call, ok, text = result JSON or the error
///   `closed`    text = why: `other-pc` | `pc-key-changed` | `update-pc` | `stale-token` |
///               `handshake-failed` | `denied:<the PC's text>` | empty (the connection ended)
pub struct LinkEvent {
    pub kind: String,
    pub text: String,
    pub bytes: Vec<u8>,
    pub id: u32,
    pub ok: bool,
}

fn event(kind: &str, text: impl Into<String>) -> LinkEvent {
    LinkEvent { kind: kind.into(), text: text.into(), bytes: Vec::new(), id: 0, ok: true }
}

pub struct ConnectArgs {
    pub url: String,
    pub label: String,
    /// This phone's Noise private key (hex), from [`new_key`].
    pub key_hex: String,
    pub phone_id: String,
    /// The PC's pinned public key; none = first pairing.
    pub pinned: Option<String>,
    pub pc_id: Option<String>,
    /// May this connect ask the user to approve the phone?
    pub pair: bool,
    /// Image hashes this phone keeps on disk (theme images).
    pub have: Vec<String>,
}

enum Req {
    Call { id: u32, cmd: String, params: String },
    Close,
}

fn sessions() -> &'static Mutex<HashMap<u32, mpsc::UnboundedSender<Req>>> {
    static S: OnceLock<Mutex<HashMap<u32, mpsc::UnboundedSender<Req>>>> = OnceLock::new();
    S.get_or_init(Default::default)
}

fn runtime() -> &'static Runtime {
    static RT: OnceLock<Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build().expect("tokio runtime")
    })
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// A new private key for this phone (hex).
#[flutter_rust_bridge::frb(sync)]
pub fn new_key() -> String {
    StaticKey::generate().private_hex()
}

/// One connection attempt, numbered by Dart. Its stream ends with `closed`.
pub fn connect(session: u32, args: ConnectArgs, sink: StreamSink<LinkEvent>) {
    let (tx, rx) = mpsc::unbounded_channel();
    sessions().lock().unwrap().insert(session, tx);
    let sink = Arc::new(sink);
    runtime().spawn(async move {
        let why = run(args, rx, sink.clone()).await.err().unwrap_or_default();
        sessions().lock().unwrap().remove(&session);
        let _ = sink.add(event("closed", why));
    });
}

/// Call the command named `cmd`; its answer arrives on the session's stream with `id`.
#[flutter_rust_bridge::frb(sync)]
pub fn call(session: u32, id: u32, cmd: String, params: String) {
    if let Some(tx) = sessions().lock().unwrap().get(&session) {
        let _ = tx.send(Req::Call { id, cmd, params });
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn close(session: u32) {
    if let Some(tx) = sessions().lock().unwrap().remove(&session) {
        let _ = tx.send(Req::Close);
    }
}

/// A WebSocket without Nagle's delay: a key press is a tiny frame that must leave at once.
struct Ws(WebSocketStream<MaybeTlsStream<TcpStream>>);

impl Ws {
    async fn open(url: &str) -> Result<Self, String> {
        let connect = tokio_tungstenite::connect_async_with_config(url, None, true);
        let (ws, _) = tokio::time::timeout(Duration::from_secs(8), connect)
            .await
            .map_err(|_| String::new())?
            .map_err(|_| String::new())?;
        Ok(Self(ws))
    }

    async fn put(&mut self, m: Message) -> Result<(), SocketError> {
        self.0.send(m).await.map_err(|e| SocketError(e.to_string()))
    }
}

impl Socket for Ws {
    async fn send(&mut self, text: String) -> Result<(), SocketError> {
        self.put(Message::Text(text.into())).await
    }

    async fn recv(&mut self) -> Option<String> {
        loop {
            if let Wire::Text(t) = self.recv_wire().await? {
                return Some(t);
            }
        }
    }

    async fn send_binary(&mut self, bytes: Vec<u8>) -> Result<(), SocketError> {
        self.put(Message::Binary(bytes.into())).await
    }

    async fn recv_wire(&mut self) -> Option<Wire> {
        loop {
            match self.0.next().await? {
                Ok(Message::Text(t)) => return Some(Wire::Text(t.to_string())),
                Ok(Message::Binary(b)) => return Some(Wire::Binary(b.to_vec())),
                Ok(Message::Close(_)) | Err(_) => return None,
                Ok(_) => continue,
            }
        }
    }
}

fn why(e: ConnectError) -> String {
    match e {
        ConnectError::OtherPc => "other-pc".into(),
        ConnectError::PcKeyChanged => "pc-key-changed".into(),
        ConnectError::UpdatePc => "update-pc".into(),
        ConnectError::NotApproved => "stale-token".into(),
        ConnectError::HandshakeFailed => "handshake-failed".into(),
        ConnectError::Denied(r) => format!("denied:{r}"),
        ConnectError::Closed | ConnectError::Io(_) => String::new(),
    }
}

fn forward(sink: &StreamSink<LinkEvent>, a: Asset) {
    let mut e = event("asset", a.name);
    e.bytes = a.bytes;
    let _ = sink.add(e);
}

fn drain(assets: &mut broadcast::Receiver<Asset>, sink: &StreamSink<LinkEvent>) {
    loop {
        match assets.try_recv() {
            Ok(a) => forward(sink, a),
            Err(TryRecvError::Lagged(_)) => continue,
            Err(_) => return,
        }
    }
}

async fn run(args: ConnectArgs, mut reqs: mpsc::UnboundedReceiver<Req>, sink: Arc<StreamSink<LinkEvent>>) -> Result<(), String> {
    let key = StaticKey::from_hex(&args.key_hex).ok_or("denied:this phone's key is unreadable")?;
    let mut opts = ConnectOptions::new(&args.label, key);
    opts.phone_id = Some(args.phone_id);
    opts.pinned_pc_key = args.pinned;
    opts.pc_id = args.pc_id;
    opts.pair = args.pair;
    opts.announce = Some(Announce { deck_view: true, binary: true, icon_atlas: true, push: true, have: args.have, ..Default::default() });
    let pairing = sink.clone();
    opts.on_pending = Some(Box::new(move |code| {
        let _ = pairing.add(event("pairing", code.unwrap_or_default()));
    }));

    // A close while connecting must not wait for the PC (it may be asking its user).
    let connecting = async {
        let socket = Ws::open(&args.url).await?;
        Link::connect(socket, opts).await.map_err(why)
    };
    let link = tokio::select! {
        link = connecting => Arc::new(link?),
        _ = async { while let Some(r) = reqs.recv().await { if matches!(r, Req::Close) { break; } } } => return Ok(()),
    };
    // Subscribe before telling Dart: what the PC pushes on approval must not be missed.
    let mut assets = link.assets();
    let mut events = link.events();
    let _ = sink.add(event("approved", link.pc_key()));
    let (answer_tx, mut answers) = mpsc::unbounded_channel::<(u32, Result<Value, String>)>();

    loop {
        // Assets first: the link queues them before the event or answer that names them.
        tokio::select! {
            biased;
            a = assets.recv() => match a {
                Ok(a) => forward(&sink, a),
                Err(RecvError::Lagged(_)) => {}
                Err(RecvError::Closed) => return Ok(()),
            },
            e = events.recv() => {
                drain(&mut assets, &sink);
                match e {
                    Ok(e) => {
                        let _ = sink.add(event("event", serde_json::json!({ "event": e.event, "payload": e.payload }).to_string()));
                    }
                    Err(RecvError::Lagged(_)) => {}
                    Err(RecvError::Closed) => return Ok(()),
                }
            }
            Some((id, result)) = answers.recv() => {
                drain(&mut assets, &sink);
                let (ok, text) = match result {
                    Ok(v) => (true, v.to_string()),
                    Err(e) => (false, e),
                };
                let mut e = event("answer", text);
                e.id = id;
                e.ok = ok;
                let _ = sink.add(e);
            }
            r = reqs.recv() => match r {
                Some(Req::Call { id, cmd, params }) => {
                    let (link, answer) = (link.clone(), answer_tx.clone());
                    tokio::spawn(async move {
                        let result = match (Command::from_name(&cmd), serde_json::from_str::<Value>(&params)) {
                            (Some(cmd), Ok(params)) => link.call(cmd, params).await.map_err(|e| e.to_string()),
                            _ => Err("unknown command".into()),
                        };
                        let _ = answer.send((id, result));
                    });
                }
                Some(Req::Close) | None => {
                    link.close();
                    return Ok(());
                }
            },
            _ = link.closed() => return Ok(()),
        }
    }
}
