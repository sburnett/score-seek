(() => {
  if (window.__scoreSeekInitialized) {
    return;
  }
  window.__scoreSeekInitialized = true;

  // Centralized DOM selector fallbacks for YouTube Music & YouTube.
  const SELECTORS = {
    video: [
      'video.video-stream.html5-main-video',
      'video.html5-main-video',
      'video'
    ],
    adActive: [
      '#movie_player.ad-showing',
      '#movie_player.ad-interrupting',
      '.ytp-ad-player-overlay',
      '.ytp-ad-module .ytp-ad-text'
    ],
    ytmTitle: [
      'ytmusic-player-bar .title.ytmusic-player-bar',
      'ytmusic-player-bar yt-formatted-string.title',
      '.content-info-wrapper .title'
    ],
    ytmArtist: [
      'ytmusic-player-bar .byline.ytmusic-player-bar',
      'ytmusic-player-bar .subtitle yt-formatted-string',
      '.content-info-wrapper .byline'
    ],
    ytTitle: [
      'h1.ytd-watch-metadata yt-formatted-string',
      'h1.title yt-formatted-string',
      '#title h1 yt-formatted-string',
      '#title h1'
    ],
    ytArtist: [
      'ytd-video-owner-renderer #channel-name a',
      '#owner #channel-name a',
      'ytd-channel-name a'
    ],
    playerTitleLink: [
      'a.ytp-title-link[href*="v="]',
      'ytmusic-player-bar a[href*="watch?v="]'
    ],
    ytmPlaylistContainers: [
      'ytmusic-playlist-shelf-renderer'
    ],
    ytmAlbumContainers: [
      'ytmusic-two-column-browse-results-renderer #secondary ytmusic-shelf-renderer',
      'ytmusic-two-column-browse-results-renderer ytmusic-playlist-shelf-renderer',
      'ytmusic-browse-response ytmusic-section-list-renderer ytmusic-shelf-renderer',
      'ytmusic-browse-response ytmusic-playlist-shelf-renderer'
    ],
    ytmQueueContainers: [
      'ytmusic-player-queue',
      '#queue'
    ],
    ytmTrackRows: [
      'ytmusic-responsive-list-item-renderer',
      'ytmusic-playlist-panel-video-renderer'
    ],
    ytmPlaylistTitle: [
      'ytmusic-two-column-browse-results-renderer ytmusic-responsive-header-renderer h1 yt-formatted-string',
      'ytmusic-responsive-header-renderer h1 yt-formatted-string',
      'ytmusic-detail-header-renderer h2 yt-formatted-string',
      'ytmusic-immersive-header-renderer h1 yt-formatted-string',
      'ytmusic-responsive-header-renderer .title'
    ],
    ytPlaylistContainers: [
      'ytd-browse[page-subtype="playlist"] ytd-playlist-video-list-renderer',
      'ytd-playlist-video-list-renderer'
    ],
    ytQueueContainers: [
      'ytd-playlist-panel-renderer'
    ],
    ytPlaylistRows: [
      'ytd-playlist-video-renderer',
      'ytd-playlist-panel-video-renderer'
    ],
    ytPlaylistTitle: [
      'ytd-browse[page-subtype="playlist"] yt-dynamic-sizing-formatted-string#container yt-formatted-string',
      'ytd-browse[page-subtype="playlist"] ytd-playlist-header-renderer h1 yt-formatted-string',
      'yt-dynamic-sizing-formatted-string#container yt-formatted-string',
      'ytd-playlist-header-renderer h1 yt-formatted-string',
      'h1.ytd-playlist-header-renderer'
    ]
  };

  let attachedVideo = null;
  let pollTimer = null;
  let lastEndedKey = null;
  let managedAutoAdvance = false;
  let pendingObserverFrame = false;

  function isRowVisible(el) {
    if (!el || !el.isConnected) return false;
    if (el.closest('[hidden]')) return false;
    const style = window.getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden') return false;
    return el.getClientRects().length > 0;
  }

  function queryFirst(selectors, root = document) {
    for (const sel of selectors) {
      const el = root.querySelector(sel);
      if (el) return el;
    }
    return null;
  }

  function queryFirstVisible(selectors, root = document) {
    for (const sel of selectors) {
      const matches = root.querySelectorAll(sel);
      for (const el of matches) {
        if (isRowVisible(el)) return el;
      }
    }
    return null;
  }

  function queryText(selectors, root = document, visibleOnly = false) {
    const el = visibleOnly ? queryFirstVisible(selectors, root) : queryFirst(selectors, root);
    if (!el) return '';
    return (el.textContent || '').replace(/\s+/g, ' ').trim();
  }

  function isYouTubeMusic() {
    return window.location.hostname === 'music.youtube.com';
  }

  function extractVideoIdFromUrl(href) {
    if (!href) return null;
    try {
      const url = new URL(href, window.location.origin);
      const v = url.searchParams.get('v');
      if (v && /^[A-Za-z0-9_-]{11}$/.test(v)) {
        return v;
      }
      if (url.hostname === 'youtu.be') {
        const seg = url.pathname.replace(/^\/+/, '').split('/')[0];
        if (seg && /^[A-Za-z0-9_-]{11}$/.test(seg)) {
          return seg;
        }
      }
    } catch (_) {
      // ignore malformed URL
    }
    return null;
  }

  function getCurrentVideoId() {
    try {
      const player = document.getElementById('movie_player');
      if (player && typeof player.getVideoData === 'function') {
        const data = player.getVideoData();
        if (data && data.video_id && /^[A-Za-z0-9_-]{11}$/.test(data.video_id)) {
          return data.video_id;
        }
      }
    } catch (_) {
      // ignore
    }

    const fromLocation = extractVideoIdFromUrl(window.location.href);
    if (fromLocation) return fromLocation;

    const link = queryFirst(SELECTORS.playerTitleLink);
    if (link) {
      const fromLink = extractVideoIdFromUrl(link.getAttribute('href') || link.href);
      if (fromLink) return fromLink;
    }

    return null;
  }

  function detectAd() {
    return queryFirst(SELECTORS.adActive) !== null;
  }

  function getTitleAndArtist() {
    if (isYouTubeMusic()) {
      const title = queryText(SELECTORS.ytmTitle) || document.title.replace(/\s*-\s*YouTube Music$/i, '').trim();
      const artist = queryText(SELECTORS.ytmArtist);
      return { title, artist };
    } else {
      const title = queryText(SELECTORS.ytTitle) || document.title.replace(/\s*-\s*YouTube$/i, '').trim();
      const artist = queryText(SELECTORS.ytArtist);
      return { title, artist };
    }
  }

  function isPlaylistOrAlbumPage() {
    const path = window.location.pathname;
    const params = new URLSearchParams(window.location.search);
    if (path.startsWith('/playlist') && params.has('list')) return true;
    if (isYouTubeMusic() && path.startsWith('/browse/')) return true;
    return false;
  }

  function postMessage(payload) {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.scoreSeek) {
        window.webkit.messageHandlers.scoreSeek.postMessage(payload);
      }
    } catch (_) {
      // ignore if handler unavailable
    }
  }

  function ensurePitchPreserved(video) {
    if (!video) return;
    try {
      video.preservesPitch = true;
      video.webkitPreservesPitch = true;
    } catch (_) {
      // ignore
    }
  }

  function buildPlaybackState() {
    const video = attachedVideo || queryFirst(SELECTORS.video);
    const { title, artist } = getTitleAndArtist();
    const videoId = getCurrentVideoId();
    const isAd = detectAd();
    const duration = video && Number.isFinite(video.duration) ? video.duration : 0;
    const currentTime = video && Number.isFinite(video.currentTime) ? video.currentTime : 0;
    const paused = video ? Boolean(video.paused) : true;
    const playbackRate = video && Number.isFinite(video.playbackRate) ? video.playbackRate : 1.0;
    const readyState = video ? Number(video.readyState || 0) : 0;

    return {
      type: 'playbackState',
      videoId: videoId || '',
      url: window.location.href,
      currentTime,
      duration,
      paused,
      playbackRate,
      readyState,
      isAd,
      title,
      artist
    };
  }

  function emitPlaybackState() {
    const state = buildPlaybackState();
    postMessage(state);
    checkNearEnd(state);
  }

  function checkNearEnd(state) {
    if (!state.videoId || state.isAd) return;
    if (state.duration <= 1.0) return;

    const remaining = state.duration - state.currentTime;
    if (remaining > 1.5) {
      if (lastEndedKey === state.videoId) {
        lastEndedKey = null;
      }
      return;
    }

    if (remaining < 0.35 && !state.paused && state.readyState >= 2 && lastEndedKey !== state.videoId) {
      lastEndedKey = state.videoId;
      if (managedAutoAdvance && attachedVideo) {
        try {
          attachedVideo.pause();
        } catch (_) {
          // ignore
        }
      }
      postMessage({
        type: 'trackEnded',
        videoId: state.videoId,
        currentTime: state.currentTime,
        duration: state.duration
      });
    }
  }

  function handleVideoEnded() {
    const state = buildPlaybackState();
    if (!state.videoId || state.isAd) return;
    if (lastEndedKey === state.videoId) return;
    lastEndedKey = state.videoId;
    postMessage({
      type: 'trackEnded',
      videoId: state.videoId,
      currentTime: state.currentTime,
      duration: state.duration
    });
  }

  function updatePollTimer() {
    const isPlaying = attachedVideo && !attachedVideo.paused && !attachedVideo.ended;
    if (isPlaying && !pollTimer) {
      pollTimer = window.setInterval(emitPlaybackState, 200);
    } else if (!isPlaying && pollTimer) {
      window.clearInterval(pollTimer);
      pollTimer = null;
    }
  }

  function detachVideo() {
    if (!attachedVideo) return;
    const v = attachedVideo;
    v.removeEventListener('play', onVideoEvent);
    v.removeEventListener('pause', onVideoEvent);
    v.removeEventListener('seeked', onVideoEvent);
    v.removeEventListener('loadedmetadata', onVideoEvent);
    v.removeEventListener('durationchange', onVideoEvent);
    v.removeEventListener('ratechange', onRateChange);
    v.removeEventListener('ended', handleVideoEnded);
    v.removeEventListener('canplay', onVideoEvent);
    attachedVideo = null;
    updatePollTimer();
  }

  function onVideoEvent() {
    updatePollTimer();
    emitPlaybackState();
  }

  function onRateChange() {
    ensurePitchPreserved(attachedVideo);
    emitPlaybackState();
  }

  function attachVideoIfNeeded() {
    const candidate = queryFirst(SELECTORS.video);
    if (candidate === attachedVideo) {
      if (attachedVideo && !attachedVideo.isConnected) {
        detachVideo();
      }
      return;
    }

    detachVideo();
    if (!candidate) return;

    attachedVideo = candidate;
    ensurePitchPreserved(attachedVideo);

    attachedVideo.addEventListener('play', onVideoEvent);
    attachedVideo.addEventListener('pause', onVideoEvent);
    attachedVideo.addEventListener('seeked', onVideoEvent);
    attachedVideo.addEventListener('loadedmetadata', onVideoEvent);
    attachedVideo.addEventListener('durationchange', onVideoEvent);
    attachedVideo.addEventListener('ratechange', onRateChange);
    attachedVideo.addEventListener('ended', handleVideoEnded);
    attachedVideo.addEventListener('canplay', onVideoEvent);

    updatePollTimer();
    emitPlaybackState();
  }

  function parseDurationText(text) {
    if (!text) return null;
    const match = text.trim().match(/^(\d+):(\d{2})(?::(\d{2}))?$/);
    if (!match) return null;
    if (match[3] !== undefined) {
      return Number(match[1]) * 3600 + Number(match[2]) * 60 + Number(match[3]);
    }
    return Number(match[1]) * 60 + Number(match[2]);
  }

  function selectPrimaryTrackRows(ytm) {
    const path = window.location.pathname;

    if (ytm) {
      // 1. Prefer album/playlist track rows (visible, non-carousel, containing a watch link).
      if (!path.startsWith('/watch')) {
        const allListRows = Array.from(document.querySelectorAll('ytmusic-responsive-list-item-renderer'))
          .filter((row) =>
            isRowVisible(row) &&
            !row.closest('ytmusic-carousel-shelf-renderer') &&
            row.querySelector('a[href*="watch?v="]')
          );

        if (allListRows.length > 0) {
          // On playlist pages, isolate rows inside the primary playlist shelf (excluding Suggestions below).
          if (path.startsWith('/playlist')) {
            const firstPlaylistShelf = allListRows
              .map((r) => r.closest('ytmusic-playlist-shelf-renderer'))
              .find((shelf) => shelf !== null);
            if (firstPlaylistShelf) {
              return allListRows.filter((r) => r.closest('ytmusic-playlist-shelf-renderer') === firstPlaylistShelf);
            }
          }

          // On album / browse pages, isolate rows belonging to the first visible tracklist shelf.
          const shelfSelector = 'ytmusic-playlist-shelf-renderer, ytmusic-shelf-renderer, ytmusic-music-shelf-renderer';
          const primaryShelf = allListRows[0].closest(shelfSelector);
          if (primaryShelf) {
            return allListRows.filter((r) => r.closest(shelfSelector) === primaryShelf);
          }

          const primaryParent = allListRows[0].parentElement;
          return primaryParent ? allListRows.filter((r) => r.parentElement === primaryParent) : allListRows;
        }
      }

      // 2. Fallback / watch page: visible player queue rows.
      const queueRows = Array.from(document.querySelectorAll('ytmusic-playlist-panel-video-renderer'))
        .filter((row) => isRowVisible(row) && row.querySelector('a[href*="watch?v="]'));
      if (queueRows.length > 0) {
        const primaryQueue = queueRows[0].closest('ytmusic-player-queue, #queue') || queueRows[0].parentElement;
        return primaryQueue ? queueRows.filter((r) => primaryQueue.contains(r)) : queueRows;
      }

      return [];
    }

    // Standard YouTube playlists & queues
    if (!path.startsWith('/watch')) {
      const ytRows = Array.from(document.querySelectorAll('ytd-playlist-video-renderer'))
        .filter((row) => isRowVisible(row) && row.querySelector('a[href*="watch?v="]'));
      if (ytRows.length > 0) {
        const primaryList = ytRows[0].closest('ytd-playlist-video-list-renderer') || ytRows[0].parentElement;
        return primaryList ? ytRows.filter((r) => primaryList.contains(r)) : ytRows;
      }
    }

    const ytQueueRows = Array.from(document.querySelectorAll('ytd-playlist-panel-video-renderer'))
      .filter((row) => isRowVisible(row) && row.querySelector('a[href*="watch?v="]'));
    if (ytQueueRows.length > 0) {
      const primaryPanel = ytQueueRows[0].closest('ytd-playlist-panel-renderer') || ytQueueRows[0].parentElement;
      return primaryPanel ? ytQueueRows.filter((r) => primaryPanel.contains(r)) : ytQueueRows;
    }

    return [];
  }

  function extractTrackList() {
    const tracks = [];
    const seen = new Set();
    const ytm = isYouTubeMusic();
    const rows = selectPrimaryTrackRows(ytm);

    for (const row of rows) {
      const anchors = Array.from(row.querySelectorAll('a[href*="watch?v="]'));
      const anchor = anchors.find((a) => (a.textContent || '').trim().length > 0) || anchors[0];
      if (!anchor) continue;
      const videoId = extractVideoIdFromUrl(anchor.getAttribute('href') || anchor.href);
      if (!videoId || seen.has(videoId)) continue;
      seen.add(videoId);

      const title = (anchor.textContent || anchor.getAttribute('title') || '').replace(/\s+/g, ' ').trim();
      let durationSeconds = null;
      const timeCandidates = row.querySelectorAll('yt-formatted-string, span, #text');
      for (const node of timeCandidates) {
        const parsed = parseDurationText(node.textContent || '');
        if (parsed !== null) {
          durationSeconds = parsed;
          break;
        }
      }

      tracks.push({
        videoId,
        title: title || videoId,
        durationSeconds,
        source: ytm ? 'youtubeMusic' : 'youtube'
      });
    }

    return tracks;
  }

  window.__scoreSeek = {
    play() {
      attachVideoIfNeeded();
      if (!attachedVideo) return false;
      ensurePitchPreserved(attachedVideo);
      try {
        const p = attachedVideo.play();
        if (p && typeof p.catch === 'function') {
          p.catch(() => {});
        }
        updatePollTimer();
        emitPlaybackState();
        return true;
      } catch (_) {
        return false;
      }
    },

    pause() {
      attachVideoIfNeeded();
      if (!attachedVideo) return false;
      try {
        attachedVideo.pause();
        updatePollTimer();
        emitPlaybackState();
        return true;
      } catch (_) {
        return false;
      }
    },

    seek(seconds) {
      attachVideoIfNeeded();
      if (!attachedVideo || !Number.isFinite(seconds)) return false;
      try {
        const duration = Number.isFinite(attachedVideo.duration) ? attachedVideo.duration : null;
        const clamped = duration !== null && duration > 0
          ? Math.max(0, Math.min(seconds, duration))
          : Math.max(0, seconds);
        attachedVideo.currentTime = clamped;
        emitPlaybackState();
        return true;
      } catch (_) {
        return false;
      }
    },

    setPlaybackRate(rate) {
      attachVideoIfNeeded();
      if (!attachedVideo || !Number.isFinite(rate)) return false;
      try {
        const clamped = Math.max(0.25, Math.min(rate, 2.0));
        ensurePitchPreserved(attachedVideo);
        attachedVideo.playbackRate = clamped;
        emitPlaybackState();
        return true;
      } catch (_) {
        return false;
      }
    },

    setManagedAutoAdvance(enabled) {
      managedAutoAdvance = Boolean(enabled);
      return managedAutoAdvance;
    },

    getMetadata() {
      attachVideoIfNeeded();
      const state = buildPlaybackState();
      return {
        videoId: state.videoId,
        title: state.title,
        artist: state.artist,
        duration: state.duration,
        url: state.url,
        source: isYouTubeMusic() ? 'youtubeMusic' : 'youtube',
        isPlaylistOrAlbum: isPlaylistOrAlbumPage()
      };
    },

    extractTrackList() {
      return extractTrackList();
    },

    extractPlaylistInfo() {
      const ytm = isYouTubeMusic();
      const rawTitle = ytm
        ? (queryText(SELECTORS.ytmPlaylistTitle, document, true) || document.title.replace(/\s*-\s*YouTube Music$/i, '').trim())
        : (queryText(SELECTORS.ytPlaylistTitle, document, true) || document.title.replace(/\s*-\s*YouTube$/i, '').trim());
      return {
        title: rawTitle || '',
        tracks: extractTrackList()
      };
    },

    pollNow() {
      attachVideoIfNeeded();
      emitPlaybackState();
    }
  };

  // Observe SPA DOM transitions and video element swaps.
  const observer = new MutationObserver(() => {
    if (pendingObserverFrame) return;
    pendingObserverFrame = true;
    window.requestAnimationFrame(() => {
      pendingObserverFrame = false;
      attachVideoIfNeeded();
    });
  });

  observer.observe(document.documentElement || document, {
    childList: true,
    subtree: true
  });

  window.addEventListener('yt-navigate-finish', () => {
    lastEndedKey = null;
    attachVideoIfNeeded();
    emitPlaybackState();
  });

  window.addEventListener('popstate', () => {
    attachVideoIfNeeded();
    emitPlaybackState();
  });

  attachVideoIfNeeded();
  emitPlaybackState();
})();
