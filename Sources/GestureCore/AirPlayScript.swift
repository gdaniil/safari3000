import Foundation

/// The JavaScript that finds the page's video and asks WebKit for the AirPlay device list.
public enum AirPlayScript {
    /// What the script reports back.
    public enum Result: Equatable, Sendable {
        /// The picker was requested and a button was added over the video.
        /// `streamOnly` means the video has no address of its own, so AirPlay may not play it.
        case requested(streamOnly: Bool)
        /// The video is inside a player from another site, which the script can't reach.
        case embeddedPlayer(URL)
        case noVideo

        public init(_ reply: String?) {
            switch reply {
            case "requested": self = .requested(streamOnly: false)
            case "stream": self = .requested(streamOnly: true)
            case let reply? where reply.hasPrefix("frame:"):
                // The page controls this value: only ordinary web addresses may be opened.
                if let url = URL(string: String(reply.dropFirst(6))),
                   ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil {
                    self = .embeddedPlayer(url)
                } else {
                    self = .noVideo
                }
            default: self = .noVideo
            }
        }
    }

    /// WebKit opens the list only during a real click. The script tries right away and also
    /// puts a button over the video, whose click always qualifies.
    public static let source = #"""
    (() => {
      const ID = 'safari3000-airplay';
      const area = e => e.clientWidth * e.clientHeight;
      const largest = list => list.sort((a, b) => area(b) - area(a))[0];
      const videos = [], frames = [];
      const scan = root => {
        for (const e of root.querySelectorAll('*')) {
          if (e.id === ID) e.remove();
          else if (e.tagName === 'VIDEO') videos.push(e);
          else if (e.tagName === 'IFRAME') {
            try {
              if (e.contentDocument) scan(e.contentDocument);
              else frames.push(e);
            } catch (_) { frames.push(e); }
          }
          if (e.shadowRoot) scan(e.shadowRoot);
        }
      };
      scan(document);

      const video = largest(videos.filter(v => v.readyState > 0 && area(v) > 0 &&
        typeof v.webkitShowPlaybackTargetPicker === 'function'));
      if (!video) {
        const player = largest(frames.filter(f => /^https?:/.test(f.src) && area(f) >= 40000 &&
          (f.allowFullscreen || /fullscreen|autoplay|encrypted-media/.test(f.allow))));
        return player ? 'frame:' + player.src : 'none';
      }

      video.disableRemotePlayback = false;
      video.removeAttribute('webkitwirelessvideoplaybackdisabled');
      video.setAttribute('x-webkit-airplay', 'allow');

      const doc = video.ownerDocument;
      const rect = video.getBoundingClientRect();
      const button = doc.createElement('button');
      button.id = ID;
      button.type = 'button';
      button.textContent = 'AirPlay';
      Object.assign(button.style, {
        position: 'fixed', zIndex: '2147483647',
        left: Math.max(8, rect.left + rect.width / 2 - 60) + 'px',
        top: Math.max(8, rect.top + 16) + 'px',
        width: '120px', height: '36px', margin: '0', padding: '0',
        border: '0', borderRadius: '18px', cursor: 'pointer',
        background: 'rgba(0, 0, 0, 0.8)', color: '#fff',
        font: '600 14px -apple-system, sans-serif'
      });
      const remove = () => {
        button.remove();
        video.removeEventListener('webkitcurrentplaybacktargetiswirelesschanged', remove);
      };
      button.addEventListener('click', event => {
        event.preventDefault();
        event.stopPropagation();
        video.webkitShowPlaybackTargetPicker();
        remove();
      });
      video.addEventListener('webkitcurrentplaybacktargetiswirelesschanged', remove);
      const fullscreen = doc.fullscreenElement || doc.webkitFullscreenElement;
      const host = fullscreen && fullscreen.tagName !== 'VIDEO' ? fullscreen : doc.documentElement;
      host.appendChild(button);
      setTimeout(remove, 10000);

      video.webkitShowPlaybackTargetPicker();

      const streamOnly = (video.srcObject || video.currentSrc.startsWith('blob:')) &&
        ![...video.querySelectorAll('source')].some(s => s.src && !s.src.startsWith('blob:'));
      return streamOnly ? 'stream' : 'requested';
    })()
    """#
}
