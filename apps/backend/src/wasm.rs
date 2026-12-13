use crate::*;
use js_sys::{Function, Promise};
use wasm_bindgen::prelude::*;
use wasm_bindgen_futures::JsFuture;

// Keep the callback local to the event. Concurrent requests must never share credentials.
struct Host(Function);
impl Io for Host {
    async fn call(&self, op: &str, args: Value) -> Result<Value> {
        let promise = self
            .0
            .call2(&JsValue::UNDEFINED, &op.into(), &args.to_string().into())
            .map_err(|_| Error::Unavailable)?;
        let result = JsFuture::from(Promise::resolve(&promise))
            .await
            .map_err(|_| Error::Unavailable)?;
        let mut envelope: Value =
            serde_json::from_str(&result.as_string().ok_or(Error::Unavailable)?)
                .map_err(|_| Error::Unavailable)?;
        if let Some(status) = envelope["dbError"].as_u64() {
            return Err(Error::Db(status as u16, envelope["value"].take()));
        }
        if envelope["tooLarge"] == true {
            return Err(error(
                413,
                "payload_too_large",
                "リクエストが大きすぎます。",
            ));
        }
        Ok(envelope["value"].take())
    }
}

#[wasm_bindgen]
pub async fn handle(input: String, io: Function) -> std::result::Result<String, JsValue> {
    let incoming = serde_json::from_str(&input).map_err(|_| JsValue::NULL)?;
    let response = router::respond(&Host(io), incoming).await;
    serde_json::to_string(&response).map_err(|_| JsValue::NULL)
}
#[wasm_bindgen]
pub async fn scheduled(cron: String, io: Function) -> std::result::Result<(), JsValue> {
    if cron != "* * * * *" {
        return Err(JsValue::NULL);
    }
    notification::scheduled(&Host(io))
        .await
        .map_err(|_| JsValue::NULL)
}
