use zafe_proto::relay::ServerName;

#[test]
fn one_address_has_one_name() {
    let name = ServerName::of("https://relay.example.com");
    for same in [
        "relay.example.com",
        "https://Relay.Example.com/",
        " https://relay.example.com:443 ",
        "HTTPS://relay.example.com",
    ] {
        assert_eq!(ServerName::of(same), name, "{same}");
    }
    for other in [
        "https://relay.example.com:8443",
        "https://relay.example.com/zafe",
        "https://testnet.relay.example.com",
        "https://relay.example.co",
    ] {
        assert_ne!(ServerName::of(other), name, "{other}");
    }
    assert_eq!(
        ServerName::of("https://relay.example.com/Zafe/").as_str(),
        "relay.example.com/Zafe"
    );
}

#[test]
fn only_this_machines_addresses_need_no_name() {
    for here in [
        "http://127.0.0.1:8787",
        "http://localhost",
        "http://10.0.2.2:8787",
        "http://[::1]:8787",
    ] {
        assert!(ServerName::of(here).is_this_machine(), "{here}");
    }
    for elsewhere in [
        "https://relay.example.com",
        "https://localhost.example.com",
        "https://127.0.0.1.example.com",
        "https://10.0.2.3",
        "https://example.com/localhost",
        "",
    ] {
        assert!(!ServerName::of(elsewhere).is_this_machine(), "{elsewhere}");
    }
}
