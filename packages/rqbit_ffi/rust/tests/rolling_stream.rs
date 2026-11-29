use std::{io::SeekFrom, net::Ipv4Addr, time::Duration};

use anyhow::Context;
use librqbit::{
    create_torrent, spawn_utils::BlockingSpawner, AddTorrent, AddTorrentOptions,
    CreateTorrentOptions, ListenerOptions, Session, SessionOptions,
};
use tempfile::tempdir;
use tokio::{
    io::{AsyncReadExt, AsyncSeekExt},
    time::timeout,
};

#[tokio::test(flavor = "multi_thread")]
async fn rolling_stream_evicts_and_refetches() -> anyhow::Result<()> {
    timeout(Duration::from_secs(45), exercise_rolling_stream()).await?
}

async fn exercise_rolling_stream() -> anyhow::Result<()> {
    const PIECE: usize = 64 * 1024;
    const CACHE: u64 = 8 * 1024 * 1024;
    // This exceeds the configured byte limit and the cache's 256-piece limit.
    let contents: Vec<_> = (0..384 * PIECE)
        .map(|i| ((i / PIECE) ^ (i % 251)) as u8)
        .collect();
    let seed_dir = tempdir()?;
    let client_dir = tempdir()?;
    let source = seed_dir.path().join("movie.bin");
    std::fs::write(&source, &contents)?;
    let torrent = create_torrent(
        &source,
        CreateTorrentOptions {
            piece_length: Some(PIECE as u32),
            ..Default::default()
        },
        &BlockingSpawner::new(1),
    )
    .await?;
    let torrent_bytes = torrent.as_bytes()?;
    let seed = Session::new_with_opts(
        seed_dir.path().into(),
        SessionOptions {
            dht: None,
            listen: Some(ListenerOptions {
                listen_addr: (Ipv4Addr::LOCALHOST, 0).into(),
                ..Default::default()
            }),
            ..Default::default()
        },
    )
    .await?;
    seed.add_torrent(
        AddTorrent::from_bytes(torrent_bytes.clone()),
        Some(AddTorrentOptions {
            overwrite: true,
            ..Default::default()
        }),
    )
    .await?
    .into_handle()
    .context("seed missing")?
    .wait_until_completed()
    .await?;

    let peer = seed.listen_addr().context("seed listener missing")?;
    let client = Session::new_with_opts(
        client_dir.path().into(),
        SessionOptions {
            dht: None,
            ..Default::default()
        },
    )
    .await?;
    let add = |rolling_cache| {
        client.add_torrent(
            AddTorrent::from_bytes(torrent_bytes.clone()),
            Some(AddTorrentOptions {
                initial_peers: Some(vec![peer]),
                rolling_cache,
                only_files: rolling_cache.then_some(vec![0]),
                playback_cache_bytes: rolling_cache.then_some(CACHE),
                ..Default::default()
            }),
        )
    };
    let rolling = add(true).await?.into_handle().context("stream missing")?;
    let mut stream = rolling.clone().stream(0).await?;
    let mut read = vec![0; PIECE];
    for expected in contents.chunks_exact(PIECE) {
        stream.read_exact(&mut read).await?;
        assert_eq!(read, expected);
        assert!(rolling.stats().progress_bytes <= CACHE);
    }
    assert_eq!(stream.read(&mut read).await?, 0);
    assert!(!client_dir.path().join("movie.bin").exists());

    let api = librqbit::Api::new(client.clone(), None, None);
    let (haves, _) = api.api_dump_haves(rolling.id().into())?;
    assert!(!haves.as_bitslice()[0], "the first piece should be evicted");

    stream.seek(SeekFrom::Start(0)).await?;
    stream.read_exact(&mut read).await?;
    assert_eq!(read, &contents[..PIECE]);

    client.pause(&rolling).await?;
    client.unpause(&rolling).await?;
    stream.read_exact(&mut read).await?;
    assert_eq!(read, &contents[PIECE..2 * PIECE]);

    let download = add(false)
        .await?
        .into_handle()
        .context("download missing")?;
    assert_ne!(rolling.id(), download.id());
    download.wait_until_completed().await?;
    drop(stream);
    client.delete(rolling.id().into(), true).await?;
    assert_eq!(
        std::fs::read(client_dir.path().join("movie.bin"))?,
        contents
    );
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn auto_uses_selected_file_size_and_available_space() -> anyhow::Result<()> {
    const PIECE: u64 = 4 * 1024 * 1024;
    let dir = tempdir()?;
    let free = fs2::available_space(dir.path())?;
    let large = free + PIECE;
    let small = PIECE;
    // Construct metadata for a size-only probe. Nothing seeds this pack, and
    // only the small file should be allocated by the session.
    let hashes_len = (large + small).div_ceil(PIECE) * 20;
    let mut torrent = format!(
        "d4:infod5:filesld6:lengthi{small}e4:pathl9:small.bineed6:lengthi{large}e4:pathl9:large.bineee4:name4:pack12:piece lengthi{PIECE}e6:pieces{hashes_len}:"
    ).into_bytes();
    torrent.resize(torrent.len() + usize::try_from(hashes_len)?, 0);
    torrent.extend_from_slice(b"ee");

    let session = Session::new_with_opts(
        dir.path().into(),
        SessionOptions {
            dht: None,
            ..Default::default()
        },
    )
    .await?;
    let api = librqbit::Api::new(session.clone(), None, None);
    let listed = api
        .api_add_torrent(
            AddTorrent::from_bytes(torrent.clone()),
            Some(AddTorrentOptions {
                list_only: true,
                ..Default::default()
            }),
        )
        .await?;
    assert!(listed.id.is_none());
    assert!(listed.torrent_base64.is_some());
    assert!(!dir.path().join(".nivio-playback-files").exists());

    let add = |index| {
        api.api_add_torrent(
            AddTorrent::from_bytes(torrent.clone()),
            Some(AddTorrentOptions {
                only_files: Some(vec![index]),
                playback_cache_bytes: Some(512 * 1024 * 1024),
                ..Default::default()
            }),
        )
    };
    let full = add(0).await?;
    let full_id = full.id.context("small playback torrent missing")?;
    session
        .get(full_id.into())
        .context("small playback handle missing")?
        .wait_until_initialized()
        .await?;
    let folder = std::path::Path::new(&full.output_folder);
    assert_eq!(folder.join("small.bin").metadata()?.len(), small);
    assert_eq!(folder.join("large.bin").metadata()?.len(), 0);
    assert!(!dir.path().join(".nivio-stream-cache").exists());

    let rolling = add(1).await?;
    assert_ne!(rolling.id, full.id);
    assert!(dir.path().join(".nivio-stream-cache").exists());
    assert!(!std::path::Path::new(&rolling.output_folder)
        .join("large.bin")
        .exists());
    Ok(())
}
