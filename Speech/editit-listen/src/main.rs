// SPDX-License-Identifier: GPL-3.0-or-later
//! Turns speech into text for EditIt's dictation, with TinyASR.
//!
//!   editit-listen <model folder> <language: fa or en>
//!
//! Sound comes in on stdin as 16 kHz mono 32-bit floats (little endian). Each line on stdout is one
//! JSON object: `{"ready":true}` once the model is loaded, `{"final":"…"}` for words that won't
//! change any more, `{"partial":"…"}` for the ones after them that still may. When stdin closes it
//! makes everything final and ends, which gives all of its memory back.
//!
//! Unlike the rest of EditIt this program is under the GPL, version 3 or later, because TinyASR is.

use serde_json::{json, Value};
use std::io::{self, Read, Write};
use tinyasr::{Event, Files, Models, Options, Session, Word};

fn main() {
    if let Err(message) = run() {
        eprintln!("editit-listen: {message}");
        std::process::exit(1);
    }
}

fn run() -> Result<(), String> {
    let mut args = std::env::args().skip(1);
    let folder = args.next().ok_or("missing the model folder")?;
    let language = args.next().ok_or("missing the language")?;
    let mut models = {
        let asr = unzipped(&format!("{folder}/models/en-fa.tzf.gz"))?;
        let vad = unzipped(&format!("{folder}/models/silero_vad.onnx.gz"))?;
        Models::load(Files { asr: &asr, vad: &vad })?
    };
    models.set_threads(2);
    let start = std::time::Instant::now();
    let options = Options { clock: Some(Box::new(move || start.elapsed().as_secs_f64())), ..Options::default() };
    let mut session = Session::new(&models, &language, options)?;
    say(json!({ "ready": true }))?;

    let mut input = io::stdin().lock();
    let mut bytes = vec![0u8; 64 * 1024];
    let mut have = 0;
    let mut sound = Vec::new();
    loop {
        let count = input.read(&mut bytes[have..]).map_err(|e| e.to_string())?;
        if count == 0 {
            break;
        }
        have += count;
        let whole = have / 4 * 4;
        sound.clear();
        sound.extend(bytes[..whole].chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])));
        bytes.copy_within(whole..have, 0);
        have -= whole;
        report(session.push(&sound))?;
    }
    report(session.finish())
}

fn unzipped(path: &str) -> Result<Vec<u8>, String> {
    let file = std::fs::File::open(path).map_err(|e| format!("{path}: {e}"))?;
    let mut bytes = Vec::new();
    flate2::read::GzDecoder::new(io::BufReader::new(file)).read_to_end(&mut bytes).map_err(|e| format!("{path}: {e}"))?;
    Ok(bytes)
}

fn report(events: Vec<Event>) -> Result<(), String> {
    // Only the last of several states of the open words matters.
    let last = events.iter().rposition(|e| matches!(e, Event::Partial { .. }));
    for (i, event) in events.iter().enumerate() {
        match event {
            Event::Commit(words) if !words.is_empty() => say(json!({ "final": text(words) }))?,
            Event::Partial { open, tail } if Some(i) == last => {
                let words: Vec<Word> = open.iter().chain(tail).cloned().collect();
                say(json!({ "partial": text(&words) }))?;
            }
            _ => {}
        }
    }
    Ok(())
}

fn text(words: &[Word]) -> String {
    let mut text = String::new();
    for word in words {
        if !text.is_empty() && !word.join {
            text.push(' ');
        }
        text.push_str(&word.text);
    }
    text
}

fn say(line: Value) -> Result<(), String> {
    let mut out = io::stdout().lock();
    writeln!(out, "{line}").and_then(|_| out.flush()).map_err(|e| e.to_string())
}
