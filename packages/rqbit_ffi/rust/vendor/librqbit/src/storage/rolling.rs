use std::{
    collections::HashMap,
    fs::{self, File},
    path::{Path, PathBuf},
    sync::Arc,
};

use anyhow::{Context, ensure};
use librqbit_core::lengths::{Lengths, ValidPieceIndex};
use parking_lot::RwLock;

use crate::{
    ManagedTorrentShared, TorrentMetadata,
    storage::{BoxStorageFactory, StorageFactory, StorageFactoryExt, TorrentStorage},
};

use super::filesystem::OurFileExt;

const MIB: u64 = 1024 * 1024;
pub(crate) const DEFAULT_CACHE_BYTES: u64 = 512 * MIB;
const DISK_RESERVE_BYTES: u64 = 64 * MIB;
// Bound open file handles too, including torrents with tiny pieces.
const MAX_CACHE_PIECES: usize = 256;
const LOW_STORAGE: &str = "Not enough free space for the torrent playback buffer.";

#[derive(Clone)]
pub(crate) struct RollingStorageFactory {
    pub directory: PathBuf,
    pub max_bytes: u64,
}

/// Session-owned storage for temporary videos that fit on disk in full.
pub(crate) struct PlaybackDirectory {
    _lock: File,
    directory: tempfile::TempDir,
}

impl PlaybackDirectory {
    pub(crate) fn new(output: &Path) -> anyhow::Result<Self> {
        let root = output.join(".nivio-playback-files");
        fs::create_dir_all(&root)?;
        let directory = tempfile::Builder::new()
            .prefix("session-")
            .tempdir_in(&root)?;
        let lock = File::create(directory.path().join("owner.lock"))?;
        fs2::FileExt::lock_exclusive(&lock)?;
        File::create(directory.path().join("ready"))?;

        // Recover from crashes while leaving other running app instances alone.
        for entry in fs::read_dir(&root)?.flatten() {
            if entry.path() == directory.path()
                || !entry.file_name().to_string_lossy().starts_with("session-")
                || !entry.file_type().is_ok_and(|kind| kind.is_dir())
                || !entry.path().join("ready").is_file()
            {
                continue;
            }
            let Ok(owner) = fs::OpenOptions::new()
                .write(true)
                .open(entry.path().join("owner.lock"))
            else {
                continue;
            };
            if fs2::FileExt::try_lock_exclusive(&owner).is_ok() {
                // Windows requires the lock handle to be closed before deletion.
                drop(owner);
                let _ = fs::remove_dir_all(entry.path());
            }
        }
        Ok(Self {
            _lock: lock,
            directory,
        })
    }

    pub(crate) fn path(&self) -> &Path {
        self.directory.path()
    }
}

impl StorageFactory for RollingStorageFactory {
    type Storage = RollingStorage;

    fn create(
        &self,
        _shared: &ManagedTorrentShared,
        metadata: &TorrentMetadata,
    ) -> anyhow::Result<Self::Storage> {
        let directory = &self.directory;
        std::fs::create_dir_all(directory).context("creating torrent cache directory")?;
        let lengths = *metadata.lengths();
        let available = fs2::available_space(directory).context("checking torrent cache space")?;
        let limit = (available.saturating_sub(DISK_RESERVE_BYTES) / 2).min(self.max_bytes);
        let minimum = (4 * u64::from(lengths.default_piece_length()))
            .min(lengths.total_length())
            .max(8 * MIB);
        ensure!(limit >= minimum, "{LOW_STORAGE}");

        Ok(RollingStorage {
            layout: Arc::new(Layout {
                directory: directory.clone(),
                lengths,
                offsets: metadata
                    .file_infos
                    .iter()
                    .map(|f| f.offset_in_torrent)
                    .collect(),
                limit,
            }),
            pieces: RwLock::new(Some(Pieces::default())),
        })
    }

    fn clone_box(&self) -> BoxStorageFactory {
        self.clone().boxed()
    }
}

struct Layout {
    directory: PathBuf,
    lengths: Lengths,
    offsets: Vec<u64>,
    limit: u64,
}

struct PieceFile {
    file: File,
    reserved: u64,
    order: u64,
}

#[derive(Default)]
struct Pieces {
    files: HashMap<ValidPieceIndex, PieceFile>,
    reserved: u64,
    next_order: u64,
}

/// Each open file holds one torrent piece. Dropping the file frees its storage,
/// including after a process exit, without touching regular download files.
pub struct RollingStorage {
    layout: Arc<Layout>,
    pieces: RwLock<Option<Pieces>>,
}

impl RollingStorage {
    /// Called while the live piece tracker is write-locked. The caller must
    /// invalidate every reported eviction before releasing that lock, even
    /// when opening the replacement file fails.
    pub(crate) fn reserve(
        &self,
        piece: ValidPieceIndex,
        eviction_rank: impl Fn(ValidPieceIndex) -> Option<u32>,
        evicted: &mut Vec<ValidPieceIndex>,
    ) -> anyhow::Result<bool> {
        let mut storage = self.pieces.write();
        let pieces = storage.as_mut().context("torrent cache is paused")?;
        if pieces.files.contains_key(&piece) {
            return Ok(true);
        }

        let bytes = u64::from(self.layout.lengths.piece_length(piece));
        let mut available =
            fs2::available_space(&self.layout.directory).context("checking torrent cache space")?;
        while pieces.reserved + bytes > self.layout.limit
            || pieces.files.len() >= MAX_CACHE_PIECES
            || available < DISK_RESERVE_BYTES + bytes
        {
            let victim = pieces
                .files
                .iter()
                .filter_map(|(&id, file)| Some((id, eviction_rank(id)?, file.order)))
                .max_by_key(|&(_, rank, order)| (rank, std::cmp::Reverse(order)))
                .map(|(id, _, _)| id);
            let Some(victim) = victim else {
                return Ok(false);
            };
            let removed = pieces.files.remove(&victim).unwrap();
            pieces.reserved -= removed.reserved;
            drop(removed);
            evicted.push(victim);
            if available < DISK_RESERVE_BYTES + bytes {
                available = fs2::available_space(&self.layout.directory)
                    .context("checking space after torrent piece eviction")?;
            }
        }

        let file = tempfile::tempfile_in(&self.layout.directory)
            .context("opening temporary torrent cache piece")?;
        pieces.files.insert(
            piece,
            PieceFile {
                file,
                reserved: bytes,
                order: pieces.next_order,
            },
        );
        pieces.next_order += 1;
        pieces.reserved += bytes;
        Ok(true)
    }

    fn access(
        &self,
        file_id: usize,
        offset: u64,
        len: usize,
        operation: impl FnOnce(&File, u64) -> anyhow::Result<()>,
    ) -> anyhow::Result<()> {
        if len == 0 {
            return Ok(());
        }
        let start = self.layout.offsets.get(file_id).context("invalid file")?;
        let piece = self
            .layout
            .lengths
            .compute_current_piece(offset, *start)
            .context("invalid torrent cache offset")?;
        ensure!(
            len <= piece.piece_remaining as usize,
            "torrent cache access crosses a piece"
        );

        let storage = self.pieces.read();
        let file = storage
            .as_ref()
            .and_then(|p| p.files.get(&piece.id))
            .context("torrent piece is not reserved in the cache")?;
        // librqbit-core 9.0.1's CurrentPiece::piece_offset contains the piece
        // index. Compute the byte offset from the piece's absolute start.
        operation(
            &file.file,
            start + offset - self.layout.lengths.piece_offset(piece.id),
        )
    }
}

impl TorrentStorage for RollingStorage {
    fn rolling_cache(&self) -> Option<&Self> {
        Some(self)
    }

    fn init(&mut self, _: &ManagedTorrentShared, _: &TorrentMetadata) -> anyhow::Result<()> {
        Ok(())
    }

    fn pread_exact(&self, file_id: usize, offset: u64, buf: &mut [u8]) -> anyhow::Result<()> {
        self.access(file_id, offset, buf.len(), |file, offset| {
            file.pread_exact(offset, buf)
        })
    }

    fn pwrite_all(&self, file_id: usize, offset: u64, buf: &[u8]) -> anyhow::Result<()> {
        self.access(file_id, offset, buf.len(), |file, offset| {
            file.pwrite_all(offset, buf)
        })
    }

    fn remove_file(&self, _: usize, _: &Path) -> anyhow::Result<()> {
        Ok(())
    }

    fn remove_directory_if_empty(&self, _: &Path) -> anyhow::Result<()> {
        Ok(())
    }

    fn ensure_file_length(&self, _: usize, _: u64) -> anyhow::Result<()> {
        Ok(())
    }

    fn take(&self) -> anyhow::Result<Box<dyn TorrentStorage>> {
        Ok(Box::new(Self {
            layout: self.layout.clone(),
            pieces: RwLock::new(Some(
                self.pieces
                    .write()
                    .take()
                    .context("torrent cache is paused")?,
            )),
        }))
    }
}
