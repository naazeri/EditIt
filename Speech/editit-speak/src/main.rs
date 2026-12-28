//! Reads sentences aloud for EditIt with the Pokka voice.
//!
//!   editit-speak <voice folder>
//!
//! One JSON request per line on stdin, `{"id": 1, "pieces": [{"fa": "سلام"}, {"en": "hello"}]}`.
//! Each gets one answer on stdout: the id and a byte count (both u32, little endian), then that
//! many bytes of 24 kHz mono 16-bit sound. Before the first request it answers with id 0 once the
//! voice is loaded. It ends when stdin closes, which gives all of its memory back.

use pokka_core::{GenParams, MetalEngine, PokkaFrontend, PokkaModel};
use serde::Deserialize;
use std::io::{self, BufRead, Write};

const RATE: usize = 24_000;
const LOUDNESS: f32 = 0.1;

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum Piece {
    /// Persian (or any other) text, read as written.
    Fa(String),
    /// One English word, read with English sounds.
    En(String),
    /// One English word given by its sounds.
    Ipa(String),
    /// A whole sentence in English.
    English(String),
}

#[derive(Deserialize)]
struct Request {
    id: u32,
    pieces: Vec<Piece>,
}

enum Engine {
    Metal(Box<MetalEngine>),
    Cpu,
}

fn main() {
    if let Err(message) = run() {
        eprintln!("editit-speak: {message}");
        std::process::exit(1);
    }
}

fn run() -> Result<(), String> {
    let dir = std::env::args().nth(1).ok_or("missing the voice folder")?;
    let model = PokkaModel::from_dir(&dir, false)?;
    let frontend = PokkaFrontend::from_bundle_dir(&dir)?;
    let (frames, voice) = model.resolve_voice("fa", None)?;
    let voice = voice.to_vec();
    let (model, mut engine) = match MetalEngine::from_owned(Box::new(model), 1024) {
        Ok(metal) => (None, Engine::Metal(Box::new(metal))),
        Err((model, reason)) => {
            eprintln!("editit-speak: using the CPU, Metal is unavailable: {reason}");
            (Some(model), Engine::Cpu)
        }
    };

    let mut out = io::stdout().lock();
    answer(&mut out, 0, &[])?;
    for line in io::stdin().lock().lines() {
        let line = line.map_err(|e| e.to_string())?;
        if line.trim().is_empty() {
            continue;
        }
        let request: Request = serde_json::from_str(&line).map_err(|e| e.to_string())?;
        let (ids, length) = tokens(&frontend, &request.pieces);
        let sound = if ids.len() < 2 {
            Vec::new()
        } else {
            speak(&mut engine, model.as_deref(), &ids, length, &voice, frames)?
        };
        answer(&mut out, request.id, &sound)?;
    }
    Ok(())
}

fn answer(out: &mut impl Write, id: u32, sound: &[f32]) -> Result<(), String> {
    let mut bytes = Vec::with_capacity(8 + sound.len() * 2);
    bytes.extend_from_slice(&id.to_le_bytes());
    bytes.extend_from_slice(&(sound.len() as u32 * 2).to_le_bytes());
    for sample in sound {
        bytes.extend_from_slice(&((sample.clamp(-1.0, 1.0) * 32767.0) as i16).to_le_bytes());
    }
    out.write_all(&bytes).and_then(|_| out.flush()).map_err(|e| e.to_string())
}

/// The sentence as the model's tokens, and its length in characters.
///
/// The whole sentence is one Persian request, so its tone stays even; English words inside it are
/// spelled with the model's own English sounds instead of letters.
fn tokens(frontend: &PokkaFrontend, pieces: &[Piece]) -> (Vec<u32>, usize) {
    let tokenizer = &frontend.tokenizer;
    let space = tokenizer.encode_literal(" ");
    let mut ids: Vec<u32> = tokenizer.token_to_id("<|lang:fa|>").into_iter().collect();
    let mut length = 0;
    for piece in pieces {
        match piece {
            Piece::Fa(text) => {
                let text = if ids.len() < 2 { text.trim_start() } else { text };
                ids.extend(tokenizer.encode_literal(text));
                length += text.chars().count();
            }
            Piece::En(word) => {
                ids.extend(&space);
                if word == "a" {
                    // As a letter's name; on its own the dictionary has the article.
                    ids.extend(sounds(frontend, "ˈA"));
                } else {
                    ids.extend(frontend.encode("en", word, None).into_iter().skip(1));
                }
                length += word.chars().count() + 1;
            }
            Piece::Ipa(ipa) => {
                ids.extend(&space);
                ids.extend(sounds(frontend, ipa));
                length += ipa.chars().count() + 1;
            }
            Piece::English(text) => {
                let text = frontend.normalize("en", text, None);
                return (frontend.encode("en", &text, None), text.chars().count());
            }
        }
    }
    (ids, length)
}

fn sounds(frontend: &PokkaFrontend, ipa: &str) -> Vec<u32> {
    ipa.chars().filter_map(|c| frontend.tokenizer.token_to_id(&format!("<en:{c}>"))).collect()
}

fn speak(
    engine: &mut Engine, model: Option<&PokkaModel>, ids: &[u32], length: usize, voice: &[f32], frames: usize,
) -> Result<Vec<f32>, String> {
    // Now and then a sentence runs on into nonsense, a lone word even most of the time. One that is
    // too long for its text, or far too short (it skipped a part), is made again; a few words are so quick to make that they get more tries.
    let short = length < 16;
    let longest = if short { length as f32 * 0.07 + 0.3 } else { length as f32 * 0.1 + 0.9 } * RATE as f32;
    let shortest = if short { 0.3 } else { length as f32 * 0.045 } * RATE as f32;
    let seeds: &[u64] = if short { &[470, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11] } else { &[470, 1, 2, 3] };
    let mut best: Option<(Vec<f32>, f32)> = None; // The sound, and how far its length is off.
    for &seed in seeds {
        let params = GenParams { seed, temp: 0.25, ..GenParams::default() };
        let mut sound: Vec<f32> = Vec::new();
        let mut emit = |pcm: &[f32]| {
            sound.extend_from_slice(pcm);
            (sound.len() as f32) < longest + 2.0 * RATE as f32
        };
        match engine {
            Engine::Metal(metal) => {
                metal.stream_until(ids, voice, frames, &params, None, &mut emit)?;
            }
            Engine::Cpu => {
                let model = model.ok_or("no model")?;
                model.stream_until(ids, voice, frames, &params, None, &mut emit);
            }
        }
        let sound = trim(&sound);
        let size = sound.len() as f32;
        let off = (shortest - size).max(size - longest).max(0.0);
        let fits = off == 0.0;
        if best.as_ref().is_none_or(|(_, least)| off < *least) {
            best = Some((sound.to_vec(), off));
        }
        if fits {
            break;
        }
    }
    let mut sound = best.map(|(sound, _)| sound).unwrap_or_default();
    level(&mut sound);
    Ok(sound)
}

/// Cuts the silence at both ends.
fn trim(sound: &[f32]) -> &[f32] {
    let loud = |s: &f32| s.abs() > 0.012;
    let (Some(first), Some(last)) = (sound.iter().position(loud), sound.iter().rposition(loud)) else {
        return &[];
    };
    let pad = RATE / 50;
    &sound[first.saturating_sub(pad)..(last + 2 * pad).min(sound.len())]
}

/// Brings every sentence to the same loudness, without clipping.
fn level(sound: &mut [f32]) {
    let (mut sum, mut count, mut peak) = (0f64, 0usize, 0f32);
    for s in sound.iter() {
        peak = peak.max(s.abs());
        if s.abs() > 0.02 {
            sum += (*s as f64) * (*s as f64);
            count += 1;
        }
    }
    if count == 0 {
        return;
    }
    let gain = (LOUDNESS / (sum / count as f64).sqrt() as f32).min(0.95 / peak);
    sound.iter_mut().for_each(|s| *s *= gain);
}
