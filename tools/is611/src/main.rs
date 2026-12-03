//! Tool for Innostor IS611 adapters running the CHS patch: shows the IDE
//! drive, sets its geometry and transfer mode, and flashes the firmware

mod adapter;
mod drive;
mod flash;
mod identify;
mod scsi;

#[cfg(target_os = "linux")]
#[path = "os/linux.rs"]
mod os;
#[cfg(windows)]
#[path = "os/windows.rs"]
mod os;

use std::io::Write;
use std::path::PathBuf;
use std::process::ExitCode;

use anyhow::Result;
use clap::{Parser, Subcommand};

use crate::adapter::Adapter;
use crate::os::{disk_label, have_rights, parse_disk};

#[derive(Parser)]
#[command(
    name = "is611",
    version,
    about = "Shows and sets the IDE drive behind an IS611 adapter running the CHS patch, and flashes the adapter.",
    after_help = format!("{}\n\n{AFTER_HELP}", os::DISK_HELP)
)]
struct Cli {
    /// The adapter's disk (see below), or "monitor" to show every IS611 that
    /// comes online. Without it the IS611 disks are listed
    disk: Option<String>,

    #[command(subcommand)]
    command: Option<Command>,
}

const AFTER_HELP: &str = "\
Without a command the drive is shown: what it reports, and for IDE drives the geometry and transfer mode.

Each drive on the adapter (SATA, IDE master, IDE slave) is its own disk; the commands work on the drive behind the disk you give.
The settings are lost when the adapter loses power or is reset!";

#[derive(Subcommand)]
enum Command {
    /// Measure the read speed (disk only)
    Bench,
    /// Spin the drive down, the next access spins it up (disk only)
    #[command(visible_alias = "spindown")]
    Standby,
    /// Find the geometry with test reads, then set it (IDE CHS drives only)
    Probe,
    /// Set this geometry, for example 615/4/17 (IDE CHS drives only)
    Chs {
        #[arg(value_parser = parse_geometry)]
        geometry: (u32, u8, u8),
    },
    /// Set the transfer mode (IDE only)
    Mode {
        #[command(subcommand)]
        mode: Mode,
    },
    /// Turn block mode on, with this many sectors per command (the most the
    /// drive supports without a number; IDE only)
    Block {
        #[arg(value_parser = clap::value_parser!(u8).range(2..=128))]
        sectors: Option<u8>,
    },
    /// Reset the adapter, back to its own choices (not through an optical drive)
    Reset,
    /// Back up the flash, then write the settings and the patch, or a backup
    /// (not through an optical drive)
    Flash {
        /// Settings sector, for example out/settings_0937.bin
        #[arg(required_unless_present = "restore")]
        settings: Option<PathBuf>,
        /// Patch, for example out/patch_0937.bin
        #[arg(required_unless_present = "restore")]
        patch: Option<PathBuf>,
        /// Write this 64 KB flash backup instead
        #[arg(long, value_name = "BACKUP", conflicts_with_all = ["settings", "patch"])]
        restore: Option<PathBuf>,
    },
}

#[derive(Subcommand)]
pub enum Mode {
    /// This Ultra DMA mode
    Udma {
        #[arg(value_parser = clap::value_parser!(u8).range(0..=6))]
        mode: u8,
    },
    /// No DMA (drives with buggy UDMA firmware), optionally this PIO mode
    Pio {
        #[arg(value_parser = clap::value_parser!(u8).range(0..=4))]
        mode: Option<u8>,
    },
    /// Let the adapter choose again
    Auto,
}

fn parse_geometry(text: &str) -> Result<(u32, u8, u8), String> {
    let usage = || "geometry must be cylinders/heads/sectors, for example 615/4/17".to_string();
    let parts: Vec<u32> = text.split('/').map(|p| p.parse().map_err(|_| usage())).collect::<Result<_, _>>()?;
    let [c, h, s] = parts[..] else { return Err(usage()) };
    if !(1..=65536).contains(&c) {
        return Err("cylinders must be 1 to 65536".into());
    }
    if !(1..=16).contains(&h) {
        return Err("heads must be 1 to 16".into());
    }
    if !(1..=255).contains(&s) {
        return Err("sectors must be 1 to 255".into());
    }
    Ok((c, h as u8, s as u8))
}

/// The disks of every IS611, with the drive's place on the adapter
fn list() {
    let adapters = os::find_adapters();
    if adapters.is_empty() {
        println!("No IS611 adapter (USB ID 1F75:0611) found.");
        return;
    }

    let rows: Vec<(String, &str, String)> = adapters
        .keys()
        .map(|id| {
            let place = match Adapter::open(id) {
                // The ROM passes vendor commands for an optical drive to the drive
                Ok(a) if !a.is_is611() => "CD/DVD",
                // Only this package's firmware tells which drive a disk is
                Ok(a) if a.patch_matches().unwrap_or(false) => match a.peek1(adapter::LUN_TYPE) {
                    Ok(1) => "SATA",
                    Ok(2) => "IDE master",
                    Ok(3) => "IDE slave",
                    _ => "",
                },
                _ => "",
            };
            (os::disk_arg(id), place, os::describe(id))
        })
        .collect();

    let width = rows.iter().map(|r| r.0.len()).max().unwrap_or(0);
    println!("IS611 disks:");
    for (disk, place, name) in rows {
        println!("  {disk:width$}  {place:10}  {name}");
    }
    println!("Run: is611 <disk>");
}

/// An IS611 disk that doesn't answer vendor commands: a CD/DVD drive's
pub fn optical_disk(id: &os::DiskId) {
    println!("{} is a CD/DVD drive on the adapter, and the adapter passes", disk_label(id));
    println!("every command for it on to the drive, so is611 can't reach the");
    println!("adapter through it. Use another disk of the adapter (run is611");
    println!("without arguments to list them), or disconnect the CD/DVD drive.");
}

/// Ask, true if the answer is YES
pub fn confirm(question: &str) -> bool {
    print!("{question}");
    let _ = std::io::stdout().flush();
    let mut answer = String::new();
    std::io::stdin().read_line(&mut answer).is_ok() && answer.trim() == "YES"
}

fn run(cli: Cli) -> Result<i32> {
    let Some(disk) = cli.disk else {
        list();
        return Ok(0);
    };

    if disk == "monitor" && cli.command.is_none() {
        if !have_rights() {
            return Ok(1);
        }
        drive::monitor();
    }

    let Some(id) = parse_disk(&disk) else {
        println!("{disk} is not a disk. {}, run without arguments to list them.", os::DISK_HELP);
        return Ok(1);
    };

    // Files are checked before anything is sent to the adapter
    if let Some(Command::Flash { settings, patch, restore }) = &cli.command {
        let image = match restore {
            Some(backup) => flash::restore_image(backup)?,
            None => flash::build_image(settings.as_ref().unwrap(), patch.as_ref().unwrap())?,
        };
        if !have_rights() {
            return Ok(1);
        }
        return flash::flash(&id, image);
    }

    if !have_rights() {
        return Ok(1);
    }
    let a = match Adapter::open(&id) {
        Ok(a) => a,
        Err(e) => {
            println!("Cannot open {}! ({e:#})", disk_label(&id));
            return Ok(1);
        }
    };
    if !a.is_is611() {
        if a.d.on_is611_usb() {
            optical_disk(&id);
        } else {
            println!("{} is not on an IS611 adapter (USB ID 1F75:0611).", disk_label(&id));
        }
        return Ok(1);
    }

    if let Some(Command::Reset) = cli.command {
        a.reset();
        println!("Adapter reset, please wait a few seconds...");
        return Ok(0);
    }

    if !a.patch_matches()? {
        println!("The adapter doesn't run the firmware from this package, flash it first.");
        return Ok(1);
    }

    if drive::is_sata(&a)? {
        return match cli.command {
            None => drive::show_sata(&a).map(|_| 0),
            Some(Command::Bench) => drive::bench(&a),
            Some(Command::Standby) => Ok(drive::standby(&a)),
            _ => {
                println!("{} is the SATA drive, this command is for IDE drives only.", disk_label(&id));
                Ok(1)
            }
        };
    }

    let found = drive::drives(&a)?;
    let Some(d) = drive::this_drive(&a, &found)? else {
        println!("{} is not an IDE hard disk on the adapter.", disk_label(&id));
        return Ok(1);
    };

    match cli.command {
        None => drive::show(&a, &found, d).map(|_| 0),
        Some(Command::Bench) => drive::bench(&a),
        Some(Command::Standby) => Ok(drive::standby(&a)),
        Some(Command::Mode { mode }) => drive::set_mode(&a, &found, d, &mode),
        Some(Command::Block { sectors }) => drive::set_block(&a, d, sectors),
        Some(Command::Probe) if drive::is_chs(d) => drive::probe_geometry(&a, d),
        Some(Command::Chs { geometry: (c, h, s) }) if drive::is_chs(d) => drive::confirm_geometry(&a, d, c, h, s),
        Some(Command::Probe | Command::Chs { .. }) => Ok(1),
        Some(Command::Reset | Command::Flash { .. }) => unreachable!(),
    }
}

fn main() -> ExitCode {
    // Rust ignores SIGPIPE, so `is611 ... | head` would panic on the next print
    #[cfg(unix)]
    // SAFETY: restores the default handler before any other thread exists
    unsafe {
        libc::signal(libc::SIGPIPE, libc::SIG_DFL);
    }

    match run(Cli::parse()) {
        Ok(code) => ExitCode::from(code as u8),
        Err(e) => {
            println!("Error: {e:#}");
            ExitCode::FAILURE
        }
    }
}
