//! Text for the overview from IDENTIFY data and the adapter's drive table

/// IDENTIFY data is 256 words, low byte first
pub fn word(data: &[u8], number: usize) -> u16 {
    u16::from_le_bytes([data[2 * number], data[2 * number + 1]])
}

/// ATA strings keep two characters per word, the first in the high byte
pub fn string(data: &[u8], first: usize, last: usize) -> String {
    let text: Vec<u8> = (first..=last).flat_map(|n| word(data, n).to_be_bytes()).collect();
    String::from_utf8_lossy(&text).trim().to_string()
}

pub fn size_text(sectors: u64, sector_size: u64) -> String {
    format!("{sectors} sectors, {}", bytes_text(sectors * sector_size))
}

/// MB and MiB below 10 GB, GB and GiB above
fn bytes_text(bytes: u64) -> String {
    let bytes = bytes as f64;
    if bytes < 1e10 {
        format!("{:.1} MB, {:.1} MiB", bytes / 1e6, bytes / (1u64 << 20) as f64)
    } else {
        format!("{:.1} GB, {:.1} GiB", bytes / 1e9, bytes / (1u64 << 30) as f64)
    }
}

fn yes_no(flag: bool) -> &'static str {
    if flag { "yes" } else { "no" }
}

/// Newer IDENTIFY words are filled in when bit 14 is set and bit 15 clear
fn word_valid(w: u16) -> bool {
    w & 0xC000 == 0x4000
}

/// Number of the highest of the low bits that is set
pub fn highest_bit(w: u16, bits: u32) -> Option<u32> {
    (0..bits).rev().find(|n| w & (1 << n) != 0)
}

/// Number of the bit set in the high byte (the mode in use)
fn selected_bit(w: u16, bits: u32) -> Option<u32> {
    (0..bits).find(|n| w & (0x100 << n) != 0)
}

/// Old drives give their PIO mode in word 51, newer ones add 3 and 4 in
/// word 64 (valid with word 53 bit 1)
fn pio_maximum(data: &[u8]) -> u16 {
    let mut pio = word(data, 51) >> 8;
    if word(data, 53) & 0x02 != 0 {
        let advanced = word(data, 64);
        if advanced & 0x01 != 0 {
            pio = 3;
        }
        if advanced & 0x02 != 0 {
            pio = 4;
        }
    }
    pio
}

/// Word 88 bits 0..6: the drive's Ultra DMA modes (valid with word 53 bit 2)
pub fn udma_modes(data: &[u8]) -> u16 {
    if word(data, 53) & 0x04 != 0 { word(data, 88) & 0x7F } else { 0 }
}

/// The PIO mode the patch leaves set, by the rules it and the ROM use.
/// Request bit 7: the mode in bits 0..2 was set with this tool
pub fn pio_current(table: &[u8], request: u8, any_chs: bool) -> u8 {
    let mut mode = if request & 0x80 != 0 {
        request & 7
    } else if any_chs {
        0 // a drive without LBA on the bus: the patch sets mode 0
    } else {
        4
    };

    // The ROM gives modes 4 and 3 only when every drive on the bus has them:
    // device table +0 bit 0 = drive there, +1 bit 3 = PIO 4, bit 2 = PIO 3
    let lacks = |bit: u8| (0..2).any(|i| table[15 * i] & 0x01 != 0 && table[15 * i + 1] & bit == 0);
    if mode == 4 && lacks(0x08) {
        mode = 3;
    }
    if mode == 3 && lacks(0x04) {
        mode = 2;
    }
    mode
}

/// Every mode the drive reports, one line per kind
pub fn transfer_modes(data: &[u8]) -> Vec<String> {
    let mut lines = vec![(0..=pio_maximum(data)).map(|m| format!("PIO{m}")).collect::<Vec<_>>().join(" ")];

    // Word 63: multiword DMA modes in bits 0..2
    let supported = word(data, 63);
    let dma: Vec<String> = (0..3).filter(|m| supported & (1 << m) != 0).map(|m| format!("MWDMA{m}")).collect();
    if !dma.is_empty() {
        // The IS611 ROM only uses PIO and Ultra DMA, never word 63
        lines.push(dma.join(" ") + " (MWDMA unsupported on IS611)");
    }

    let supported = udma_modes(data);
    let ultra: Vec<String> = (0..7).filter(|m| supported & (1 << m) != 0).map(|m| format!("UDMA{m}")).collect();
    if !ultra.is_empty() {
        lines.push(ultra.join(" "));
    }
    lines
}

/// The DMA mode the drive reports as in use
pub fn dma_current(data: Option<&[u8]>) -> String {
    let mut current = "DMA".to_string();
    if let Some(data) = data {
        if let Some(dma) = selected_bit(word(data, 63), 3) {
            current = format!("MWDMA{dma}");
        }
        if word(data, 53) & 0x04 != 0
            && let Some(ultra) = selected_bit(word(data, 88), 7)
        {
            current = format!("UDMA{ultra}");
        }
    }
    current
}

pub fn lba_size_text(data: &[u8]) -> String {
    // Word 49 bit 9: LBA, the sector count is in words 60..61
    if word(data, 49) & 0x0200 == 0 {
        return "N/A".into();
    }
    let mut sectors = word(data, 60) as u64 | (word(data, 61) as u64) << 16;

    // Word 83 bit 10: 48 bit LBA, its sector count is in words 100..103
    let support = word(data, 83);
    if word_valid(support) && support & 0x0400 != 0 {
        sectors = (0..4).map(|n| (word(data, 100 + n) as u64) << (16 * n)).sum();
    }

    // Word 106 bit 12: sectors longer than 512 bytes, words 117..118 give
    // the length in words
    let mut sector_size = 512u64;
    let layout = word(data, 106);
    if word_valid(layout) && layout & 0x1000 != 0 {
        sector_size = 2 * (word(data, 117) as u64 | (word(data, 118) as u64) << 16);
    }

    format!("{sectors} sectors, {sector_size} bytes per sector ({})", bytes_text(sectors * sector_size))
}

pub fn block_text(data: Option<&[u8]>, table: &[u8], index: usize) -> String {
    // Device table +1 bit 7: the adapter uses READ/WRITE MULTIPLE, +3 = sectors
    let adapter = if table[15 * index + 1] & 0x80 != 0 {
        format!("the adapter uses {}", table[15 * index + 3])
    } else {
        "not used by the adapter".into()
    };
    let Some(data) = data else { return format!("N/A, {adapter}") };

    // Word 47: most sectors per READ/WRITE MULTIPLE, 0 = no block mode
    match word(data, 47) & 0xFF {
        0 => "not supported".into(),
        most => format!("up to {most} sectors per command, {adapter}"),
    }
}

pub fn iordy_text(control: u8, data: Option<&[u8]>) -> String {
    // IDE control bit 4: the adapter waits for IORDY now
    let adapter = if control & 0x10 != 0 { "enabled" } else { "disabled" };
    let Some(data) = data else { return format!("N/A, {adapter}") };

    // Word 49 bit 11: the drive can stretch cycles with IORDY, bit 10: and
    // can have it switched off
    let capabilities = word(data, 49);
    if capabilities & 0x0800 == 0 {
        format!("not supported, {adapter}")
    } else if capabilities & 0x0400 != 0 {
        format!("supported, {adapter}, can be toggled")
    } else {
        format!("supported, {adapter}, can NOT be toggled")
    }
}

/// Words 67 and 68: shortest PIO cycle without and with IORDY, in ns (valid
/// with word 53 bit 1)
pub fn cycle_text(data: &[u8]) -> String {
    if word(data, 53) & 0x02 == 0 {
        return "N/A".into();
    }
    format!("{} ns, {} ns with IORDY", word(data, 67), word(data, 68))
}

/// Word 80: one bit per ATA version supported, the highest counts
pub fn version_text(data: &[u8]) -> String {
    match word(data, 80) {
        0 | 0xFFFF => "N/A".into(),
        versions => match highest_bit(versions & 0x7FFE, 15) {
            Some(8) => "ATA8-ACS".into(),
            Some(n @ 9..) => format!("ACS-{}", n - 7),
            Some(highest) => format!("ATA-{highest}"),
            None => "N/A".into(),
        },
    }
}

/// Word 106 bit 13: several logical sectors per physical one, 2^bits 3..0
pub fn physical_sector_text(data: &[u8]) -> Option<String> {
    let layout = word(data, 106);
    if !word_valid(layout) || layout & 0x2000 == 0 {
        return None;
    }
    let mut logical = 512u32;
    if layout & 0x1000 != 0 {
        logical = 2 * (word(data, 117) as u32 | (word(data, 118) as u32) << 16);
    }
    Some(format!("{} bytes physical", logical << (layout & 0x0F)))
}

/// Word 217: 1 = no rotation (SSD), 0401h-FFFEh = rpm
pub fn rotation_text(data: &[u8]) -> Option<String> {
    match word(data, 217) {
        1 => Some("SSD (no rotation)".into()),
        rpm @ 0x0401..=0xFFFE => Some(format!("{rpm} rpm")),
        _ => None,
    }
}

const SATA_SPEEDS: [&str; 3] = ["1.5", "3.0", "6.0"];

/// Word 76 bits 1..3: Gen1..3 supported, word 77 bits 1..3: current speed
pub fn sata_text(data: &[u8]) -> Option<String> {
    let capabilities = word(data, 76);
    if capabilities == 0 || capabilities == 0xFFFF {
        return None;
    }
    let supported: Vec<&str> = (0..3).filter(|i| capabilities & (2 << i) != 0).map(|i| SATA_SPEEDS[i]).collect();
    let mut text = format!("{} Gb/s", supported.join(", "));
    if let Some(current) = SATA_SPEEDS.get(((word(data, 77) >> 1) & 7).wrapping_sub(1) as usize) {
        text += &format!(", drive at {current} Gb/s");
    }
    Some(text)
}

/// Link speed from the adapter's SStatus SPD (bits 7..4 of the first byte)
pub fn link_text(sstatus: u8) -> String {
    match SATA_SPEEDS.get(((sstatus >> 4) as usize).wrapping_sub(1)) {
        Some(speed) => format!("{speed} Gb/s"),
        None => "no link".into(),
    }
}

/// Word 76 bit 8 and the queue depth in word 75, word 169 bit 0 for TRIM
pub fn sata_features_text(data: &[u8]) -> String {
    let ncq = word(data, 76) & 0x0100 != 0;
    let ncq = if ncq { format!("yes ({} commands)", (word(data, 75) & 0x1F) + 1) } else { "no".into() };
    format!("NCQ {ncq}, TRIM {}", yes_no(word(data, 169) & 1 != 0))
}

/// Word 21: buffer size in 512 byte sectors, old drives fill it in
pub fn cache_text(data: &[u8]) -> String {
    match word(data, 21) {
        0 | 0xFFFF => "N/A".into(),
        sectors => format!("{} KB", sectors as u32 * 512 / 1024),
    }
}

/// Words 82 and 83 are filled in when word 83 says so
pub fn features_text(data: &[u8]) -> String {
    let support = word(data, 83);
    if !word_valid(support) {
        return "N/A, the drive does not report them".into();
    }
    let sets = word(data, 82);
    format!(
        "SMART {}, power management {}, write cache {}, 48 bit LBA {}",
        yes_no(sets & 0x0001 != 0),
        yes_no(sets & 0x0008 != 0),
        yes_no(sets & 0x0020 != 0),
        yes_no(support & 0x0400 != 0)
    )
}
