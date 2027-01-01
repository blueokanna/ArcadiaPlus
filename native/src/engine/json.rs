use std::io::{self, ErrorKind, Read, Write};

pub(super) struct Io<T>(pub T);

pub(super) fn write(writer: impl Write, value: &impl nextjson::NsonSerialize) -> io::Result<()> {
    nextjson::to_writer(Io(writer), value).map_err(|error| io::Error::other(error.to_string()))
}

impl<T: Read> nextjson::Read for Io<T> {
    fn read(&mut self, bytes: &mut [u8]) -> nextjson::Result<usize> {
        self.0.read(bytes).map_err(|error| {
            if error.kind() == ErrorKind::Interrupted {
                nextjson::Error::interrupted()
            } else {
                nextjson::Error::custom(error.to_string())
            }
        })
    }
}

impl<T: Write> nextjson::Write for Io<T> {
    fn write_all(&mut self, bytes: &[u8]) -> nextjson::Result<()> {
        self.0
            .write_all(bytes)
            .map_err(|error| nextjson::Error::custom(error.to_string()))
    }

    fn flush(&mut self) -> nextjson::Result<()> {
        self.0
            .flush()
            .map_err(|error| nextjson::Error::custom(error.to_string()))
    }
}
