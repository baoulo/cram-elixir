//! Batch CRAM record decoder.
//!
//! Sequences arrive from Elixir. This crate does not open a socket and does not
//! read a FASTA path of its own.

use std::{
    io::{self, Cursor, Read, Seek},
    sync::{
        atomic::{AtomicBool, Ordering},
        Mutex,
    },
};

use noodles_cram as cram;
use noodles_fasta::{self as fasta, record::Definition};
use noodles_sam as sam;
use rustler::{Atom, Binary, Encoder, Env, NewBinary, ResourceArc, Term};
use sam::alignment::{record::cigar::op::Kind, record::Cigar as _, record_buf::data::field::Value};

mod atoms {
    rustler::atoms! {
        ok,
        error,
        path,
        binary,
        interval,
        unmapped,
        cont,
        done,
        cancelled,
        char,
        hex,
        raw,
        array,
        bad_slice,
        reference_missing,
        io,
    }
}

struct Decoder {
    state: Mutex<DecoderState>,
    cancelled: AtomicBool,
}

struct DecoderState {
    reader: cram::io::Reader<Box<dyn Read + Send>>,
    header: sam::Header,
    repository: fasta::Repository,
    container: cram::io::reader::Container,
    pending: std::vec::IntoIter<sam::alignment::RecordBuf>,
    finished: bool,
    live: bool,
    batch_size: usize,
}

#[rustler::resource_impl]
impl rustler::Resource for Decoder {}

#[rustler::nif]
fn open<'a>(env: Env<'a>, source: Term<'a>, references: Term<'a>, batch_size: usize) -> Term<'a> {
    match open_decoder(source, references, batch_size) {
        Ok(decoder) => (atoms::ok(), ResourceArc::new(decoder)).encode(env),
        Err((reason, detail)) => (atoms::error(), reason, detail).encode(env),
    }
}

#[rustler::nif(schedule = "DirtyCpu")]
fn next_batch<'a>(env: Env<'a>, decoder: ResourceArc<Decoder>) -> Term<'a> {
    match take_batch(&decoder, env) {
        Ok((records, status)) => (atoms::ok(), records, status).encode(env),
        Err((reason, detail)) => (atoms::error(), reason, detail).encode(env),
    }
}

#[rustler::nif]
fn cancel(decoder: ResourceArc<Decoder>) -> Atom {
    decoder.cancelled.store(true, Ordering::Relaxed);
    atoms::ok()
}

#[rustler::nif(schedule = "DirtyCpu")]
fn query<'a>(
    env: Env<'a>,
    source: Term<'a>,
    references: Term<'a>,
    index: Term<'a>,
    region: Term<'a>,
    batch_size: usize,
) -> Term<'a> {
    match open_query(source, references, index, region, batch_size) {
        Ok(decoder) => (atoms::ok(), ResourceArc::new(decoder)).encode(env),
        Err((reason, detail)) => (atoms::error(), reason, detail).encode(env),
    }
}

fn open_decoder(
    source: Term,
    references: Term,
    batch_size: usize,
) -> Result<Decoder, (Atom, String)> {
    let inner = read_source(source)?;
    let repository = repository(references)?;
    let mut reader = cram::io::reader::Builder::default()
        .set_reference_sequence_repository(repository.clone())
        .build_from_reader(inner);

    let header = reader.read_header().map_err(io_error)?;
    let batch_size = batch_size.max(1);

    Ok(Decoder {
        state: Mutex::new(DecoderState {
            reader,
            header,
            repository,
            container: cram::io::reader::Container::default(),
            pending: Vec::new().into_iter(),
            finished: false,
            live: true,
            batch_size,
        }),
        cancelled: AtomicBool::new(false),
    })
}

fn read_source(source: Term) -> Result<Box<dyn Read + Send>, (Atom, String)> {
    let (tag, value): (Atom, Term) = source.decode().map_err(|_| bad_arg())?;

    if tag == atoms::path() {
        let path: String = value.decode().map_err(|_| bad_arg())?;
        let file = std::fs::File::open(path).map_err(io_error)?;
        Ok(Box::new(file))
    } else if tag == atoms::binary() {
        let bytes: Binary = value.decode().map_err(|_| bad_arg())?;
        Ok(Box::new(Cursor::new(bytes.as_slice().to_vec())))
    } else {
        Err(bad_arg())
    }
}

fn repository(references: Term) -> Result<fasta::Repository, (Atom, String)> {
    let references: Vec<(String, String, String)> = references.decode().map_err(|_| bad_arg())?;
    let mut records = Vec::with_capacity(references.len());

    for (name, _md5, sequence) in references {
        let definition = Definition::new(name, None);
        let sequence = fasta::record::Sequence::from(sequence.into_bytes());
        records.push(fasta::Record::new(definition, sequence));
    }

    Ok(fasta::Repository::new(records))
}

fn take_batch<'a>(
    decoder: &Decoder,
    env: Env<'a>,
) -> Result<(Vec<Term<'a>>, Atom), (Atom, String)> {
    if decoder.cancelled.load(Ordering::Relaxed) {
        return Ok((Vec::new(), atoms::cancelled()));
    }

    let mut state = match decoder.state.lock() {
        Ok(guard) => guard,
        Err(poisoned) => poisoned.into_inner(),
    };

    if state.finished {
        return Ok((Vec::new(), atoms::done()));
    }

    let batch_size = state.batch_size;
    let mut records = Vec::new();

    while records.len() < batch_size {
        if decoder.cancelled.load(Ordering::Relaxed) {
            state.finished = true;
            let terms = encode_records(env, &state.header, &records);
            return Ok((terms, atoms::cancelled()));
        }

        match state.pending.next() {
            Some(record) => records.push(record),
            None if !state.live => {
                state.finished = true;
                let terms = encode_records(env, &state.header, &records);
                return Ok((terms, atoms::done()));
            }
            None => match pull_container(&mut state) {
                Ok(true) => {
                    state.finished = true;
                    let terms = encode_records(env, &state.header, &records);
                    return Ok((terms, atoms::done()));
                }
                Ok(false) => {}
                Err(error) => {
                    state.finished = true;
                    return Err(error);
                }
            },
        }
    }

    let terms = encode_records(env, &state.header, &records);
    Ok((terms, atoms::cont()))
}

fn pull_container(state: &mut DecoderState) -> Result<bool, (Atom, String)> {
    let previous = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));

    let result =
        std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| pull_container_inner(state)));

    std::panic::set_hook(previous);

    match result {
        Ok(value) => value,
        Err(payload) => Err(panic_error(&payload)),
    }
}

fn panic_error(payload: &Box<dyn std::any::Any + Send>) -> (Atom, String) {
    let text = if let Some(text) = payload.downcast_ref::<&str>() {
        (*text).to_string()
    } else if let Some(text) = payload.downcast_ref::<String>() {
        text.clone()
    } else {
        String::new()
    };

    if text.to_ascii_lowercase().contains("reference") {
        (
            atoms::reference_missing(),
            "reference sequence was not available to the decoder".to_string(),
        )
    } else {
        (
            atoms::bad_slice(),
            "record decoder stopped on this container".to_string(),
        )
    }
}

fn pull_container_inner(state: &mut DecoderState) -> Result<bool, (Atom, String)> {
    if state
        .reader
        .read_container(&mut state.container)
        .map_err(io_error)?
        == 0
    {
        return Ok(true);
    }

    let compression_header = state.container.compression_header().map_err(io_error)?;
    let header = &state.header;
    let repository = state.repository.clone();

    let records = state
        .container
        .slices()
        .map(|result| {
            let slice = result.map_err(io_error)?;
            let (core_data_src, external_data_srcs) = slice.decode_blocks().map_err(io_error)?;

            slice
                .records(
                    repository.clone(),
                    header,
                    &compression_header,
                    &core_data_src,
                    &external_data_srcs,
                )
                .map_err(io_error)?
                .into_iter()
                .map(|record| {
                    sam::alignment::RecordBuf::try_from_alignment_record(header, &record)
                        .map_err(io_error)
                })
                .collect::<Result<Vec<_>, _>>()
        })
        .collect::<Result<Vec<_>, _>>()?
        .into_iter()
        .flatten()
        .collect::<Vec<_>>();

    state.pending = records.into_iter();
    Ok(false)
}

fn encode_records<'a>(
    env: Env<'a>,
    header: &sam::Header,
    records: &[sam::alignment::RecordBuf],
) -> Vec<Term<'a>> {
    records
        .iter()
        .map(|record| encode_record(env, header, record))
        .collect()
}

fn encode_record<'a>(
    env: Env<'a>,
    header: &sam::Header,
    record: &sam::alignment::RecordBuf,
) -> Term<'a> {
    let qname = record.name().map(copy_bytes);
    let flag = record.flags().bits();
    let rname = reference_name(header, record.reference_sequence_id());
    let pos = record.alignment_start().map(position_value);
    let mapq = mapping_quality(record);
    let cigar = cigar_string(record.cigar());
    let rnext = mate_name(header, record);
    let pnext = record.mate_alignment_start().map(position_value);
    let tlen = record.template_length();
    let seq = sequence_bases(record);
    let qual = quality_ascii(record);
    let tags = tag_terms(env, record);

    vec![
        maybe_bin(env, qname.as_deref()),
        flag.encode(env),
        bin(env, &rname),
        pos.encode(env),
        mapq.encode(env),
        bin(env, &cigar),
        bin(env, &rnext),
        pnext.encode(env),
        tlen.encode(env),
        maybe_bin(env, seq.as_deref()),
        maybe_bin(env, qual.as_deref()),
        tags.encode(env),
    ]
    .encode(env)
}

fn bin<'a>(env: Env<'a>, bytes: &[u8]) -> Term<'a> {
    let mut binary = NewBinary::new(env, bytes.len());
    binary.as_mut_slice().copy_from_slice(bytes);
    binary.into()
}

fn maybe_bin<'a>(env: Env<'a>, bytes: Option<&[u8]>) -> Term<'a> {
    match bytes {
        Some(bytes) => bin(env, bytes),
        None => rustler::types::atom::nil().encode(env),
    }
}

fn reference_name(header: &sam::Header, id: Option<usize>) -> Vec<u8> {
    match id.and_then(|id| header.reference_sequences().get_index(id)) {
        Some((name, _)) => copy_bytes(name),
        None => b"*".to_vec(),
    }
}

fn mate_name(header: &sam::Header, record: &sam::alignment::RecordBuf) -> Vec<u8> {
    match record.mate_reference_sequence_id() {
        None => b"*".to_vec(),
        Some(id) if record.reference_sequence_id() == Some(id) => b"=".to_vec(),
        Some(id) => reference_name(header, Some(id)),
    }
}

fn mapping_quality(record: &sam::alignment::RecordBuf) -> Option<u8> {
    match record.mapping_quality() {
        Some(quality) => Some(quality.get()),
        None if record.flags().is_unmapped() => Some(0),
        None => None,
    }
}

fn position_value(position: noodles_core::Position) -> usize {
    position.get()
}

fn sequence_bases(record: &sam::alignment::RecordBuf) -> Option<Vec<u8>> {
    if record.sequence().is_empty() {
        None
    } else {
        Some(record.sequence().as_ref().to_vec())
    }
}

fn quality_ascii(record: &sam::alignment::RecordBuf) -> Option<Vec<u8>> {
    if record.quality_scores().is_empty() {
        None
    } else {
        Some(
            record
                .quality_scores()
                .as_ref()
                .iter()
                .map(|score| score.saturating_add(33))
                .collect(),
        )
    }
}

fn cigar_string(cigar: &sam::alignment::record_buf::Cigar) -> Vec<u8> {
    if cigar.is_empty() {
        return b"*".to_vec();
    }

    let mut out = String::new();

    for op in cigar.iter().flatten() {
        out.push_str(&op.len().to_string());
        out.push(kind_char(op.kind()));
    }

    out.into_bytes()
}

fn kind_char(kind: Kind) -> char {
    match kind {
        Kind::Match => 'M',
        Kind::Insertion => 'I',
        Kind::Deletion => 'D',
        Kind::Skip => 'N',
        Kind::SoftClip => 'S',
        Kind::HardClip => 'H',
        Kind::Pad => 'P',
        Kind::SequenceMatch => '=',
        Kind::SequenceMismatch => 'X',
    }
}

fn tag_terms<'a>(env: Env<'a>, record: &sam::alignment::RecordBuf) -> Vec<Term<'a>> {
    record
        .data()
        .iter()
        .map(|(tag, value)| {
            let name = bin(env, tag.as_ref());
            (name, value_term(env, value)).encode(env)
        })
        .collect()
}

fn value_term<'a>(env: Env<'a>, value: &Value) -> Term<'a> {
    match value {
        Value::Character(byte) => (atoms::char(), bin(env, &[*byte])).encode(env),
        Value::Int8(number) => i64::from(*number).encode(env),
        Value::UInt8(number) => i64::from(*number).encode(env),
        Value::Int16(number) => i64::from(*number).encode(env),
        Value::UInt16(number) => i64::from(*number).encode(env),
        Value::Int32(number) => i64::from(*number).encode(env),
        Value::UInt32(number) => i64::from(*number).encode(env),
        Value::Float(number) => f64::from(*number).encode(env),
        Value::String(text) => bin(env, &copy_bytes(text)).encode(env),
        Value::Hex(text) => {
            let text = copy_bytes(text);

            match decode_hex(&text) {
                Some(bytes) => (atoms::hex(), bin(env, &bytes)).encode(env),
                None => (atoms::raw(), bin(env, &text)).encode(env),
            }
        }
        Value::Array(array) => array_term(env, array),
    }
}

fn array_term<'a>(
    env: Env<'a>,
    array: &sam::alignment::record_buf::data::field::value::Array,
) -> Term<'a> {
    use sam::alignment::record_buf::data::field::value::Array;

    match array {
        Array::Int8(values) => array_numbers(env, "c", values.iter().map(|n| i64::from(*n))),
        Array::UInt8(values) => array_numbers(env, "C", values.iter().map(|n| i64::from(*n))),
        Array::Int16(values) => array_numbers(env, "s", values.iter().map(|n| i64::from(*n))),
        Array::UInt16(values) => array_numbers(env, "S", values.iter().map(|n| i64::from(*n))),
        Array::Int32(values) => array_numbers(env, "i", values.iter().map(|n| i64::from(*n))),
        Array::UInt32(values) => array_numbers(env, "I", values.iter().map(|n| i64::from(*n))),
        Array::Float(values) => {
            let numbers: Vec<f64> = values.iter().map(|n| f64::from(*n)).collect();
            (atoms::array(), "f", numbers).encode(env)
        }
    }
}

fn array_numbers<'a, I>(env: Env<'a>, subtype: &str, values: I) -> Term<'a>
where
    I: Iterator<Item = i64>,
{
    let numbers: Vec<i64> = values.collect();
    (atoms::array(), subtype, numbers).encode(env)
}

fn copy_bytes(bytes: impl AsRef<[u8]>) -> Vec<u8> {
    bytes.as_ref().to_vec()
}

fn decode_hex(bytes: &[u8]) -> Option<Vec<u8>> {
    if bytes.is_empty() || !bytes.len().is_multiple_of(2) {
        return None;
    }

    let mut out = Vec::with_capacity(bytes.len() / 2);
    let mut index = 0;

    while index < bytes.len() {
        let high = hex_value(bytes[index])?;
        let low = hex_value(bytes[index + 1])?;
        out.push((high << 4) | low);
        index += 2;
    }

    Some(out)
}

fn hex_value(byte: u8) -> Option<u8> {
    match byte {
        b'0'..=b'9' => Some(byte - b'0'),
        b'a'..=b'f' => Some(byte - b'a' + 10),
        b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    }
}

fn io_error(error: io::Error) -> (Atom, String) {
    let detail: String = error.to_string().chars().take(200).collect();
    (classify(&detail), detail)
}

fn classify(detail: &str) -> Atom {
    let lower = detail.to_ascii_lowercase();

    if lower.contains("reference") {
        atoms::reference_missing()
    } else if lower.contains("unexpected eof") || lower.contains("failed to fill") {
        atoms::io()
    } else {
        atoms::bad_slice()
    }
}

fn bad_arg() -> (Atom, String) {
    (
        atoms::io(),
        "native decoder rejected its arguments".to_string(),
    )
}

fn open_query(
    source: Term,
    references: Term,
    index: Term,
    region: Term,
    batch_size: usize,
) -> Result<Decoder, (Atom, String)> {
    let (header, records) = collect_query(source, references, index, region)?;
    let reader = cram::io::reader::Builder::default()
        .build_from_reader(Box::new(Cursor::new(Vec::<u8>::new())) as Box<dyn Read + Send>);

    Ok(Decoder {
        state: Mutex::new(DecoderState {
            reader,
            header,
            repository: fasta::Repository::default(),
            container: cram::io::reader::Container::default(),
            pending: records.into_iter(),
            finished: false,
            live: false,
            batch_size: batch_size.max(1),
        }),
        cancelled: AtomicBool::new(false),
    })
}

fn collect_query(
    source: Term,
    references: Term,
    index: Term,
    region: Term,
) -> Result<(sam::Header, Vec<sam::alignment::RecordBuf>), (Atom, String)> {
    let previous = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));

    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        collect_query_inner(source, references, index, region)
    }));

    std::panic::set_hook(previous);

    match result {
        Ok(value) => value,
        Err(payload) => Err(panic_error(&payload)),
    }
}

fn collect_query_inner(
    source: Term,
    references: Term,
    index: Term,
    region: Term,
) -> Result<(sam::Header, Vec<sam::alignment::RecordBuf>), (Atom, String)> {
    let inner = read_seek_source(source)?;
    let repository = repository(references)?;
    let mut reader = cram::io::reader::Builder::default()
        .set_reference_sequence_repository(repository)
        .build_from_reader(inner);
    let header = reader.read_header().map_err(io_error)?;
    let index = build_index(index)?;

    let records = match decode_region(region)? {
        QueryRegion::Unmapped => reader
            .query_unmapped(&header, &index)
            .map_err(io_error)?
            .map(|record| record.map_err(io_error))
            .collect::<Result<Vec<_>, _>>()?,
        QueryRegion::Interval { name, start, end } => {
            let start = noodles_core::Position::new(start).ok_or_else(bad_arg)?;
            let end = noodles_core::Position::new(end).ok_or_else(bad_arg)?;
            let region = noodles_core::Region::new(name, start..=end);

            reader
                .query(&header, &index, &region)
                .map_err(io_error)?
                .records()
                .map(|record| record.map_err(io_error))
                .collect::<Result<Vec<_>, _>>()?
        }
    };

    Ok((header, records))
}

enum QueryRegion {
    Unmapped,
    Interval {
        name: String,
        start: usize,
        end: usize,
    },
}

fn decode_region(region: Term) -> Result<QueryRegion, (Atom, String)> {
    if let Ok(tag) = region.decode::<Atom>() {
        if tag == atoms::unmapped() {
            return Ok(QueryRegion::Unmapped);
        }
    }

    let (tag, name, start, end): (Atom, String, usize, usize) =
        region.decode().map_err(|_| bad_arg())?;

    if tag == atoms::interval() && start > 0 && end >= start {
        Ok(QueryRegion::Interval { name, start, end })
    } else {
        Err(bad_arg())
    }
}

fn build_index(index: Term) -> Result<cram::crai::Index, (Atom, String)> {
    let rows: Vec<(i64, i64, i64, u64, u64, u64)> = index.decode().map_err(|_| bad_arg())?;
    let mut records = Vec::with_capacity(rows.len());

    for (seqid, start, span, offset, landmark, slice_length) in rows {
        if span < 0 {
            return Err(bad_arg());
        }

        let reference_sequence_id = if seqid < 0 {
            None
        } else {
            Some(seqid as usize)
        };
        let alignment_start = usize::try_from(start)
            .ok()
            .and_then(noodles_core::Position::new);

        records.push(cram::crai::Record::new(
            reference_sequence_id,
            alignment_start,
            span as usize,
            offset,
            landmark,
            slice_length,
        ));
    }

    Ok(records)
}

enum SeekSource {
    File(std::fs::File),
    Memory(Cursor<Vec<u8>>),
}

impl Read for SeekSource {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        match self {
            Self::File(file) => file.read(buf),
            Self::Memory(cursor) => cursor.read(buf),
        }
    }
}

impl Seek for SeekSource {
    fn seek(&mut self, pos: io::SeekFrom) -> io::Result<u64> {
        match self {
            Self::File(file) => file.seek(pos),
            Self::Memory(cursor) => cursor.seek(pos),
        }
    }
}

fn read_seek_source(source: Term) -> Result<SeekSource, (Atom, String)> {
    let (tag, value): (Atom, Term) = source.decode().map_err(|_| bad_arg())?;

    if tag == atoms::path() {
        let path: String = value.decode().map_err(|_| bad_arg())?;
        let file = std::fs::File::open(path).map_err(io_error)?;
        Ok(SeekSource::File(file))
    } else if tag == atoms::binary() {
        let bytes: rustler::Binary = value.decode().map_err(|_| bad_arg())?;
        Ok(SeekSource::Memory(Cursor::new(bytes.as_slice().to_vec())))
    } else {
        Err(bad_arg())
    }
}

rustler::init!("Elixir.CRAM.Native");
