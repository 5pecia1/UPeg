use std::sync::mpsc;
use std::time::{Duration, Instant};

use axum::body::{Body, to_bytes};
use http::Request;
use tokio::sync::mpsc::unbounded_channel;
use tower::ServiceExt as _;
use upeg_core::Surface;
use upeg_runtime::{CancellationToken, active_cancellation};

use super::{HttpState, Response, Router, StatusCode, auth, cors, router_with_state, work};
use serde_json::{Value, json};

const TOOL_ID: &str = "http_worker.wait";

#[derive(Clone, Copy, Debug)]
enum Lane {
    Rest,
    Ndjson,
    McpJson,
    McpSse,
}

const LANES: [Lane; 4] = [Lane::Rest, Lane::Ndjson, Lane::McpJson, Lane::McpSse];

impl Lane {
    fn call(self, id: &str) -> Request<Body> {
        let (path, accept, request) = match self {
            Self::Rest => (
                format!("/v1/tools/{id}"),
                "application/json",
                json!({ "input": "0x10" }),
            ),
            Self::Ndjson => (
                format!("/v1/tools/{id}/stream"),
                "application/x-ndjson",
                json!({ "input": "0x10" }),
            ),
            Self::McpJson | Self::McpSse => (
                "/mcp".to_owned(),
                if matches!(self, Self::McpSse) {
                    "text/event-stream"
                } else {
                    "application/json"
                },
                json!({
                    "jsonrpc": "2.0",
                    "id": 1,
                    "method": "tools/call",
                    "params": { "name": id, "arguments": { "input": "0x10" } },
                }),
            ),
        };
        Request::post(path)
            .header("accept", accept)
            .header("content-type", "application/json")
            .body(Body::from(request.to_string()))
            .unwrap()
    }

    fn streams(self) -> bool {
        matches!(self, Self::Ndjson | Self::McpSse)
    }
}

async fn request(router: &Router, request: Request<Body>) -> Response {
    router.clone().oneshot(request).await.unwrap()
}

async fn assert_host_busy(response: Response) {
    assert_eq!(response.status(), StatusCode::SERVICE_UNAVAILABLE);
    let body = to_bytes(response.into_body(), usize::MAX).await.unwrap();
    let value: Value = serde_json::from_slice(&body).unwrap();
    assert_eq!(value["error"]["code"], "host_busy");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 1)]
async fn execution_admission_is_shared_and_cancellation_keeps_the_slot_until_exit() {
    let mut state = HttpState::new(
        auth::HostTokens::with_agents("", Vec::new()),
        true,
        false,
        cors::OriginPolicy::default(),
    );
    state.dispatch = work::WorkPool::new(1);
    let router = router_with_state(state);
    let mut meta = upeg_runtime::toolbox_tool("num.hex_to_decimal")
        .unwrap()
        .as_ref()
        .clone();
    meta.id = TOOL_ID.into();
    meta.toolkit = "http_worker".into();
    meta.local_id = "wait".into();
    meta.boards.clear();
    meta.surfaces = vec![Surface::Http, Surface::Mcp];
    let (started, mut running) = unbounded_channel::<(CancellationToken, mpsc::Sender<()>)>();
    let _tool =
        upeg_runtime::toolbox_add_single_text_tool_with_dispatcher_managed(meta, move |_| {
            let token = active_cancellation().expect("HTTP tool must see the connection token");
            let (release, wait) = mpsc::channel();
            started.send((token, release)).unwrap();
            wait.recv_timeout(Duration::from_secs(5)).unwrap();
            Ok("16".into())
        });

    for lane in LANES {
        let app = router.clone();
        let call = tokio::spawn(async move { request(&app, lane.call(TOOL_ID)).await });
        let (cancel, release) = tokio::time::timeout(Duration::from_secs(3), running.recv())
            .await
            .expect("dispatch begins")
            .expect("dispatch reported its cancellation token");
        let app = router.clone();
        let begin = Instant::now();
        let health = tokio::spawn(async move {
            request(&app, Request::get("/healthz").body(Body::empty()).unwrap()).await
        })
        .await
        .unwrap();
        assert_eq!(health.status(), StatusCode::OK);
        assert!(
            begin.elapsed() < Duration::from_millis(300),
            "{lane:?} stalled /healthz"
        );

        let control = Request::post("/mcp")
            .body(Body::from(
                json!({
                    "jsonrpc": "2.0", "id": 2, "method": "initialize"
                })
                .to_string(),
            ))
            .unwrap();
        let control = request(&router, control).await;
        assert_eq!(control.status(), StatusCode::OK);
        assert!(control.headers().contains_key("mcp-session-id"));

        for overloaded in LANES {
            assert_host_busy(request(&router, overloaded.call(TOOL_ID)).await).await;
        }
        if lane.streams() {
            let stream = call.await.unwrap();
            assert_eq!(stream.status(), StatusCode::OK);
            drop(stream);
        } else {
            call.abort();
            assert!(call.await.unwrap_err().is_cancelled());
        }
        assert!(cancel.is_cancelled());
        assert_host_busy(request(&router, Lane::Rest.call(TOOL_ID)).await).await;
        release.send(()).unwrap();

        let deadline = Instant::now() + Duration::from_secs(3);
        loop {
            let response = request(&router, Lane::Rest.call("http_worker.missing")).await;
            if response.status() == StatusCode::NOT_FOUND {
                break;
            }
            assert_eq!(response.status(), StatusCode::SERVICE_UNAVAILABLE);
            assert!(
                Instant::now() < deadline,
                "{lane:?} did not release its slot"
            );
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
    }
}
