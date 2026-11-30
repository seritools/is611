//! Firmware build tools: assemble the patch and settings, and pick the
//! shortest call/jump forms in the patch sources

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};

use anyhow::{Context, Result, bail};
use clap::{Parser, Subcommand};

#[derive(Parser)]
#[command(name = "is611-dev", about = "Builds the IS611 patch and settings. ASEM overrides the path of the asem binary.")]
struct Cli {
    #[command(subcommand)]
    command: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Assemble out/patch_0937.bin and out/settings_0937.bin, report the free bytes
    Build,
    /// Turn LCALL/LJMP to labels in src/*.a51 into ACALL/SJMP, then widen each
    /// one ASEM reports as out of range until the patch assembles. Edits the
    /// sources in place; puts them back if it can't build
    Relax,
}

const PATCH_BASE: usize = 0xF000;
const SECTOR: usize = 0x1000;
/// Start of the footer
const PATCH_END: usize = 0xFF5;

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn asem_path() -> PathBuf {
    match std::env::var_os("ASEM") {
        Some(p) => p.into(),
        None => root().join("asem51").join(if cfg!(windows) { "asem.exe" } else { "asem" }),
    }
}

/// Assemble src/<name>.a51 into out/<name>.hex and .lst: exit status and output
fn asem(name: &str) -> Result<(bool, String)> {
    let asem = asem_path();
    let out = root().join("out");
    fs::create_dir_all(&out)?;
    let r = Command::new(&asem)
        .current_dir(root().join("src"))
        .arg(format!("{name}.a51"))
        .arg(out.join(format!("{name}.hex")))
        .arg(out.join(format!("{name}.lst")))
        .output()
        .with_context(|| format!("cannot run {} (set ASEM to the asem binary)", asem.display()))?;
    let text = String::from_utf8_lossy(&r.stdout).into_owned() + &String::from_utf8_lossy(&r.stderr);
    Ok((r.status.success(), text))
}

/// Intel HEX to `size` bytes from address `base`, gaps filled with FF
fn hex_to_bin(path: &Path, base: usize, size: usize) -> Result<Vec<u8>> {
    let text = fs::read_to_string(path).with_context(|| format!("cannot read {}", path.display()))?;
    let mut image = vec![0xFF; size];
    for (n, line) in text.lines().enumerate().filter(|(_, l)| !l.trim().is_empty()) {
        let bad = || format!("{}:{}: bad record", path.display(), n + 1);
        let hex = line.trim().strip_prefix(':').with_context(bad)?;
        let bytes = (0..hex.len())
            .step_by(2)
            .map(|i| hex.get(i..i + 2).and_then(|b| u8::from_str_radix(b, 16).ok()))
            .collect::<Option<Vec<u8>>>()
            .with_context(bad)?;
        if bytes.len() < 5 || bytes.len() != 5 + bytes[0] as usize || bytes.iter().fold(0u8, |s, &b| s.wrapping_add(b)) != 0 {
            bail!(bad());
        }
        let addr = u16::from_be_bytes([bytes[1], bytes[2]]) as usize;
        match bytes[3] {
            0 => {
                let data = &bytes[4..bytes.len() - 1];
                let Some(at) = addr.checked_sub(base).filter(|at| at + data.len() <= size) else {
                    bail!("{}:{}: data at {addr:04X} is outside {base:04X}..{:04X}", path.display(), n + 1, base + size);
                };
                image[at..at + data.len()].copy_from_slice(data);
            }
            1 => break,
            t => bail!("{}:{}: record type {t:02X} not supported", path.display(), n + 1),
        }
    }
    Ok(image)
}

fn build() -> Result<()> {
    for name in ["patch_0937", "settings_0937"] {
        let (ok, text) = asem(name)?;
        if !ok {
            bail!("{name}.a51 does not assemble:\n{text}");
        }
    }
    let out = root().join("out");
    let patch = hex_to_bin(&out.join("patch_0937.hex"), PATCH_BASE, SECTOR)?;
    let settings = hex_to_bin(&out.join("settings_0937.hex"), 0, SECTOR)?;
    fs::write(out.join("patch_0937.bin"), &patch)?;
    fs::write(out.join("settings_0937.bin"), &settings)?;

    let free = patch[..PATCH_END].iter().rev().take_while(|&&b| b == 0xFF).count();
    println!("patch: {free} bytes free before the footer");
    Ok(())
}

/// (indent, mnemonic, gap, operands) of an instruction line
fn split_insn(line: &str) -> Option<(&str, &str, &str, &str)> {
    let word_end = |s: &str| s.find(|c: char| !(c.is_ascii_alphanumeric() || c == '_')).unwrap_or(s.len());
    let indent = &line[..line.find(|c: char| !c.is_whitespace())?];
    if indent.is_empty() {
        return None;
    }
    let rest = &line[indent.len()..];
    let mnemonic = &rest[..word_end(rest)];
    let rest = &rest[mnemonic.len()..];
    let gap = &rest[..rest.find(|c: char| !c.is_whitespace()).unwrap_or(rest.len())];
    if mnemonic.is_empty() || gap.is_empty() {
        return None;
    }
    Some((indent, mnemonic, gap, &rest[gap.len()..]))
}

/// file.a51(line): address out of range
fn out_of_range(output: &str) -> Vec<(String, usize)> {
    output
        .lines()
        .filter_map(|l| {
            let (head, _) = l.split_once("): address out of range")?;
            let (file, line) = head.rsplit_once('(')?;
            let start = file.rfind(|c: char| !(c.is_ascii_alphanumeric() || c == '_' || c == '.')).map_or(0, |i| i + 1);
            let file = &file[start..];
            file.ends_with(".a51").then(|| Some((file.to_string(), line.parse().ok()?)))?
        })
        .collect()
}

fn relax() -> Result<()> {
    let src = root().join("src");
    let mut files: Vec<String> = fs::read_dir(&src)?
        .filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|f| f.ends_with(".a51"))
        .collect();
    files.sort();
    let orig: Vec<String> = files.iter().map(|f| fs::read_to_string(src.join(f))).collect::<std::io::Result<_>>()?;
    let mut lines: Vec<Vec<String>> = orig.iter().map(|t| t.split('\n').map(String::from).collect()).collect();

    let write = |lines: &[Vec<String>]| -> Result<()> {
        for (f, l) in files.iter().zip(lines) {
            fs::write(src.join(f), l.join("\n"))?;
        }
        Ok(())
    };
    let fail = |msg: String| -> Result<()> {
        for (f, text) in files.iter().zip(&orig) {
            fs::write(src.join(f), text)?;
        }
        bail!("{msg}\nsources left unchanged")
    };

    let labels: Vec<String> = lines
        .iter()
        .flatten()
        .filter_map(|l| {
            let (label, _) = l.split_once(':')?;
            (!label.is_empty() && label.chars().all(|c| c.is_ascii_alphanumeric() || c == '_'))
                .then(|| label.to_lowercase())
        })
        .collect();

    // Code inside IF RC16_4K blocks isn't assembled, leave it alone
    for file in lines.iter_mut() {
        let mut skip = false;
        for line in file.iter_mut() {
            let s = line.trim();
            if s.starts_with("IF RC16_4K") {
                skip = true;
            } else if s == "ENDIF" {
                skip = false;
            }
            let Some((indent, mnemonic, gap, operands)) = split_insn(line) else { continue };
            let target_end = operands.find(|c: char| !(c.is_ascii_alphanumeric() || c == '_')).unwrap_or(operands.len());
            let short = match mnemonic {
                "LCALL" => "ACALL",
                "LJMP" => "SJMP",
                _ => continue,
            };
            if !skip && target_end > 0 && labels.contains(&operands[..target_end].to_lowercase()) {
                *line = format!("{indent}{short}{gap}{operands}");
            }
        }
    }

    for _ in 0..100 {
        write(&lines)?;
        let (ok, text) = asem("patch_0937")?;
        let errors = out_of_range(&text);
        if errors.is_empty() {
            if !ok {
                fail(text)?;
            }
            println!("patch assembles, run is611-dev build");
            return Ok(());
        }
        for (file, n) in errors {
            let Some(i) = files.iter().position(|f| *f == file) else {
                return fail(format!("{file}({n}): address out of range, not a file this edits"));
            };
            let line = &mut lines[i][n - 1];
            let wider = match split_insn(line) {
                Some((indent, m @ ("SJMP" | "AJMP" | "ACALL"), gap, operands)) => {
                    let wide = match m {
                        "SJMP" => "AJMP",
                        "AJMP" => "LJMP",
                        _ => "LCALL",
                    };
                    format!("{indent}{wide}{gap}{operands}")
                }
                _ => return fail(format!("{file}({n}): out of range and not widenable: {}", line.trim())),
            };
            *line = wider;
        }
    }
    fail("did not converge".into())
}

fn main() -> ExitCode {
    let result = match Cli::parse().command {
        Cmd::Build => build(),
        Cmd::Relax => relax(),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("Error: {e:#}");
            ExitCode::FAILURE
        }
    }
}
