pub enum Data<'a> {
    None,
    In(usize),
    Out(&'a [u8]),
}

pub fn cdb_hex(cdb: &[u8]) -> String {
    cdb.iter().map(|b| format!("{b:02x}")).collect()
}

/// Page aligned buffer, as direct disk reads need
pub struct AlignedBuf {
    buf: Vec<u8>,
    at: usize,
    len: usize,
}

impl AlignedBuf {
    pub fn new(len: usize) -> AlignedBuf {
        let buf = vec![0u8; len + 4096];
        let at = buf.as_ptr().align_offset(4096);
        AlignedBuf { buf, at, len }
    }

    pub fn as_mut(&mut self) -> &mut [u8] {
        &mut self.buf[self.at..self.at + self.len]
    }
}
