//! Connects to a real IRC server and prints what happens.
//!
//! ```sh
//! cargo run -p squircle-engine --example connect -- irc.libera.chat mynick '#channel'
//! ```
//!
//! The channel is optional. Add `--plaintext` to connect without TLS on
//! port 6667. Lines typed on standard input are sent as raw IRC commands
//! (for example `PRIVMSG #channel :hello`); end of input quits.

use squircle_client::{Config, Event};
use squircle_engine::{EngineEvent, spawn};
use squircle_net::ConnectOptions;
use squircle_proto::Message;
use tokio::io::{AsyncBufReadExt, BufReader};

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let mut plaintext = false;
    let mut positional = Vec::new();
    for argument in std::env::args().skip(1) {
        if argument == "--plaintext" {
            plaintext = true;
        } else {
            positional.push(argument);
        }
    }
    let (Some(host), Some(nick)) = (positional.first(), positional.get(1)) else {
        eprintln!("usage: connect [--plaintext] <host> <nick> [channel]");
        std::process::exit(2);
    };
    let channel = positional.get(2).cloned();

    let options = if plaintext {
        ConnectOptions::plaintext(host.as_str())
    } else {
        ConnectOptions::tls(host.as_str())
    };
    println!("-- connecting to {}:{}", options.host, options.port);
    let (handle, mut events) = spawn(options, Config::new(nick.as_str()));

    let mut input = BufReader::new(tokio::io::stdin()).lines();
    let mut input_open = true;
    loop {
        tokio::select! {
            event = events.recv() => match event {
                Some(EngineEvent::Connected) => println!("-- connected"),
                Some(EngineEvent::Received(message)) => {
                    println!("<< {}", message.encode().unwrap_or_else(|_| format!("{message:?}")));
                }
                Some(EngineEvent::Session(event)) => {
                    println!("-- {event:?}");
                    if let (Event::Registered { .. }, Some(channel)) = (&event, &channel) {
                        let _ = handle.send(Message::new("JOIN", [channel.as_str()]));
                    }
                }
                Some(EngineEvent::Rejected(rejected)) => println!("-- unusable line: {rejected:?}"),
                Some(EngineEvent::SendFailed { failure, .. }) => println!("-- not sent: {failure}"),
                // This example asks for no reconnection, so these two never come.
                Some(EngineEvent::Lost { disconnect, retry_in }) => {
                    println!("-- {disconnect}; trying again in {} s", retry_in.as_secs());
                }
                Some(EngineEvent::Reconnecting) => println!("-- connecting again"),
                Some(EngineEvent::Disconnected(reason)) => {
                    println!("-- {reason}");
                    break;
                }
                None => break,
            },
            line = input.next_line(), if input_open => match line {
                Ok(Some(line)) if line.trim().is_empty() => {}
                Ok(Some(line)) => match Message::parse(&line) {
                    Ok(message) => {
                        let _ = handle.send(message);
                    }
                    Err(error) => println!("-- not a valid command: {error}"),
                },
                Ok(None) | Err(_) => {
                    input_open = false;
                    let _ = handle.quit(Some("bye".to_owned()));
                }
            },
        }
    }
}
