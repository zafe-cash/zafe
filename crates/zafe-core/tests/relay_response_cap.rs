use tokio::io::{AsyncReadExt, AsyncWriteExt};
use zafe_core::relay_client::{RelayClient, RelayClientError};

async fn endless_relay() -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        while let Ok((mut socket, _)) = listener.accept().await {
            tokio::spawn(async move {
                let mut request = [0u8; 4096];
                let _ = socket.read(&mut request).await;
                let head = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n";
                if socket.write_all(head.as_bytes()).await.is_err() {
                    return;
                }
                let data = vec![b'x'; 1 << 20];
                let mut chunk = format!("{:x}\r\n", data.len()).into_bytes();
                chunk.extend_from_slice(&data);
                chunk.extend_from_slice(b"\r\n");
                while socket.write_all(&chunk).await.is_ok() {}
            });
        }
    });
    format!("http://{addr}")
}

#[tokio::test]
async fn an_endless_response_is_cut_off() {
    let relay = RelayClient::new(endless_relay().await);
    match relay.health().await {
        Err(RelayClientError::ResponseTooLarge) => {}
        other => panic!("{other:?}"),
    }
}

#[tokio::test]
async fn a_long_refusal_is_cut_short() {
    let refuse = |status: u16| {
        let status = axum::http::StatusCode::from_u16(status).unwrap();
        axum::routing::post(move || async move { (status, "x".repeat(1 << 20)) })
    };
    for status in [400, 507] {
        let router = axum::Router::new().route("/v1/inbox", refuse(status));
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
        let me = zafe_proto::Identity::generate(&mut rand::rngs::OsRng);
        let refused = RelayClient::new(format!("http://{addr}"))
            .inbox(&me, [1; 16], 0)
            .await
            .unwrap_err();
        assert!(refused.to_string().len() < 300);
    }
}

#[tokio::test]
async fn nothing_is_sent_in_the_clear_to_another_machine() {
    for url in ["http://relay.invalid", "HTTP://127.0.0.1.relay.invalid:80"] {
        match RelayClient::new(url.to_owned()).health().await {
            Err(RelayClientError::Unencrypted) => {}
            other => panic!("{url}: {other:?}"),
        }
    }
    for url in ["http://localhost:1", "http://[::1]:1", "http://127.0.0.1:1"] {
        match RelayClient::new(url.to_owned()).health().await {
            Err(RelayClientError::Transport { .. }) => {}
            other => panic!("{url}: {other:?}"),
        }
    }
}
