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
    /// comes online. Without it the USB disks are listed
    disk: Option<String>,

    #[command(subcommand)]
    command: Option<Command>,
}

const AFTER_HELP: &str = "\
Without a command the drive is shown: what it reports, geometry and transfer mode.

Each drive on the adapter (SATA, IDE master, IDE slave) is its own disk; the commands work on the IDE drive behind the disk you give.
The settings are lost when the adapter loses power or is reset!";

#[derive(Subcommand)]
enum Command {
    /// Measure the read speed
    Bench,
    /// Find the geometry with test reads, then set it
    Probe,
    /// Set this geometry, for example 615/4/17
    Chs {
        #[arg(value_parser = parse_geometry)]
        geometry: (u32, u8, u8),
    },
    /// Set the transfer mode
    Mode {
        #[command(subcommand)]
        mode: Mode,
    },
    /// Turn block mode on, with this many sectors per command (the most the
    /// drive supports without a number)
    Block {
        #[arg(value_parser = clap::value_parser!(u8).range(2..=128))]
        sectors: Option<u8>,
    },
    /// Reset the adapter, back to its own choices
    Reset,
    /// Back up the flash, then write the settings and the patch (or a backup)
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

/// Ask, true if the answer is YES
pub fn confirm(question: &str) -> bool {
    print!("{question}");
    let _ = std::io::stdout().flush();
    let mut answer = String::new();
    std::io::stdin().read_line(&mut answer).is_ok() && answer.trim() == "YES"
}

fn run(cli: Cli) -> Result<i32> {
    let Some(disk) = cli.disk else {
        os::list_disks();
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
        println!("Device doesn't look like an IS611 (with a CD/DVD drive the adapter passes vendor commands to the drive), aborting...");
        return Ok(1);
    }

    if let Some(Command::Reset) = cli.command {
        a.reset();
        println!("Adapter reset, please wait a few seconds...");
        return Ok(0);
    }

    let found = drive::drives(&a)?;
    let Some(d) = drive::this_drive(&a, &found)? else {
        println!("{} is not an IDE hard disk on the adapter.", disk_label(&id));
        return Ok(1);
    };

    match cli.command {
        None => drive::show(&a, &found, d).map(|_| 0),
        Some(Command::Bench) => drive::bench(&a),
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
