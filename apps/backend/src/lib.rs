#![cfg(any(target_arch = "wasm32", test))]
use serde_json::{Value, json};
use time::{OffsetDateTime, format_description::well_known::Rfc3339};

mod availability;
mod deletion;
mod friendship;
mod hints;
mod hosting;
mod nickname;
mod notification;
mod profile;
mod router;
mod safety;
#[cfg(target_arch = "wasm32")]
mod wasm;

#[derive(Clone)]
struct Request {
    method: String,
    body: Value,
    token: String,
    actor: String,
    idempotency_key: String,
    now: i64,
}

#[derive(Debug, PartialEq)]
enum Error {
    Api(u16, Value),
    Db(u16, Value),
    Unavailable,
}
type Result<T> = std::result::Result<T, Error>;

fn error(status: u16, code: &str, message: &str) -> Error {
    Error::Api(status, json!({"error":{"code":code,"message":message}}))
}
fn invalid(code: &str, message: &str) -> Error {
    error(400, code, message)
}
fn missing() -> Error {
    Error::Api(404, Value::Null)
}
fn inactive() -> Error {
    error(
        403,
        "account_deletion_in_progress",
        "アカウント削除の処理中です。",
    )
}

trait Io {
    async fn call(&self, op: &str, args: Value) -> Result<Value>;
}

async fn db(
    io: &impl Io,
    req: &Request,
    method: &str,
    path: &str,
    body: Value,
    prefer: &str,
) -> Result<Value> {
    let args = json!({"path":path,"method":method,"body":body,"prefer":prefer,"admin":false,"token":req.token});
    match io.call("db", args).await {
        Err(Error::Db(_, v)) if v["message"] == "account_deletion_in_progress" => Err(inactive()),
        other => other,
    }
}
async fn rpc(io: &impl Io, req: &Request, name: &str, body: Value) -> Result<Value> {
    db(io, req, "POST", &format!("/rest/v1/rpc/{name}"), body, "").await
}
async fn admin(io: &impl Io, method: &str, path: &str, body: Value, prefer: &str) -> Result<Value> {
    io.call(
        "db",
        json!({"path":path,"method":method,"body":body,"prefer":prefer,"admin":true,"token":""}),
    )
    .await
}
fn uuid(value: &str) -> bool {
    value.len() == 36
        && value.bytes().enumerate().all(|(i, c)| match i {
            8 | 13 | 18 | 23 => c == b'-',
            _ => c.is_ascii_hexdigit(),
        })
}
fn instant(value: &str) -> Option<i64> {
    let time = OffsetDateTime::parse(value, &Rfc3339).ok()?;
    i64::try_from(time.unix_timestamp_nanos().div_euclid(1_000_000)).ok()
}
fn iso(ms: i64) -> Result<String> {
    let time = OffsetDateTime::from_unix_timestamp_nanos(i128::from(ms) * 1_000_000)
        .map_err(|_| Error::Unavailable)?;
    time.format(time::macros::format_description!(
        "[year]-[month]-[day]T[hour]:[minute]:[second].[subsecond digits:3]Z"
    ))
    .map_err(|_| Error::Unavailable)
}

#[cfg(test)]
use testing::*;
#[cfg(test)]
mod testing {
    use super::*;
    use std::{cell::RefCell, collections::VecDeque};
    pub(super) fn request(method: &str, _path: &str, body: Value) -> Request {
        Request {
            method: method.into(),
            body,
            token: "access".into(),
            actor: "8e26166a-a14a-4933-a953-199798829ab5".into(),
            now: 1797120000000,
            idempotency_key: "operation-id".into(),
        }
    }
    pub(super) struct Mock {
        pub calls: RefCell<Vec<(String, Value)>>,
        results: RefCell<VecDeque<Result<Value>>>,
    }
    impl Mock {
        pub fn new(results: Vec<Result<Value>>) -> Self {
            Self {
                calls: RefCell::default(),
                results: RefCell::new(results.into()),
            }
        }
    }
    impl Io for Mock {
        async fn call(&self, op: &str, args: Value) -> Result<Value> {
            self.calls.borrow_mut().push((op.to_string(), args));
            self.results
                .borrow_mut()
                .pop_front()
                .expect("unexpected I/O")
        }
    }
    pub(super) fn run<F: std::future::Future>(f: F) -> F::Output {
        use futures_util::FutureExt;
        f.now_or_never().expect("test I/O must be ready")
    }
}
