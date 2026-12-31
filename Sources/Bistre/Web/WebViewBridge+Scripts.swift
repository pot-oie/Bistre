import WebKit

extension WebViewBridge {
    /// Injected script that intercepts `blob:` downloads (commonly used by Canvas export)
    /// and forwards the binary payload to native macOS NSSavePanel.
    static var blobDownloadUserScript: WKUserScript {
        let js = """
        (function() {
            if (window.__invokeBlobBridgeInstalled) return;
            window.__invokeBlobBridgeInstalled = true;

            document.addEventListener('click', function(event) {
                const anchor = event.target && event.target.closest ? event.target.closest('a[href^="blob:"]') : null;
                if (!anchor || anchor.hasAttribute('download')) return;
                const href = anchor.getAttribute('href');
                if (!href || !href.startsWith('blob:')) return;

                event.preventDefault();
                event.stopPropagation();

                const filename = anchor.getAttribute('download') || 'invokeai-image.png';
                fetch(href)
                    .then(res => res.blob())
                    .then(blob => {
                        if (blob.size > 64 * 1024 * 1024) {
                            window.webkit.messageHandlers.invokeNative.postMessage({action:'saveBlob', tooLarge:true});
                            return;
                        }
                        const reader = new FileReader();
                        reader.onloadend = function() {
                            const dataUrl = reader.result || '';
                            const commaIdx = dataUrl.indexOf(',');
                            const base64 = commaIdx >= 0 ? dataUrl.slice(commaIdx + 1) : '';
                            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.invokeNative) {
                                window.webkit.messageHandlers.invokeNative.postMessage({
                                    action: 'saveBlob',
                                    filename: filename,
                                    base64: base64
                                });
                            }
                        };
                        reader.readAsDataURL(blob);
                    })
                    .catch(err => console.error('[InvokeAI Desktop] blob download failed:', err));
            }, true);
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    /// Injected script that observes InvokeAI theme changes (e.g. Mocha / Dark / Light)
    /// across html, body, #root, and head style mutations with debounce & full try/catch isolation.
    static var themeSyncUserScript: WKUserScript {
        let js = """
        (function() {
            if (window.__invokeThemeSyncInstalled) return;
            window.__invokeThemeSyncInstalled = true;

            let lastSent = '';
            let debounceTimer = null;
            let colorCtx = null;

            function parseRGB(str) {
                if (!str || str === 'transparent') return null;
                const m = str.match(/rgba?\\(\\s*(\\d+)\\s*,\\s*(\\d+)\\s*,\\s*(\\d+)(?:\\s*,\\s*([\\d.]+))?\\s*\\)/i);
                if (m) {
                    const a = m[4] !== undefined ? parseFloat(m[4]) : 1;
                    if (a === 0) return null;
                    return [parseInt(m[1], 10), parseInt(m[2], 10), parseInt(m[3], 10)];
                }
                try {
                    if (!colorCtx) {
                        const c = document.createElement('canvas');
                        c.width = 1;
                        c.height = 1;
                        colorCtx = c.getContext('2d', { willReadFrequently: true });
                    }
                    if (!colorCtx) return null;
                    colorCtx.clearRect(0, 0, 1, 1);
                    colorCtx.fillStyle = 'rgba(0, 0, 0, 0)';
                    colorCtx.fillStyle = str;
                    colorCtx.fillRect(0, 0, 1, 1);
                    const d = colorCtx.getImageData(0, 0, 1, 1).data;
                    if (d[3] === 0) return null;
                    return [d[0], d[1], d[2]];
                } catch (_) {
                    return null;
                }
            }

            function sampleBackground() {
                try {
                    const candidates = [
                        document.querySelector('header'),
                        document.querySelector('[data-theme]'),
                        document.getElementById('root')?.firstElementChild,
                        document.getElementById('root'),
                        document.body,
                        document.documentElement
                    ];
                    for (const el of candidates) {
                        if (!el) continue;
                        const rgb = parseRGB(getComputedStyle(el).backgroundColor);
                        if (rgb) return rgb;
                    }
                } catch (_) {}
                return null;
            }

            function syncTheme() {
                if (document.hidden) return;
                try {
                    const rgb = sampleBackground();
                    if (!rgb) return;
                    const [r, g, b] = rgb;
                    const hex = '#' + [r, g, b].map(v => v.toString(16).padStart(2, '0')).join('');
                    if (hex === lastSent) return;
                    lastSent = hex;
                    const luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
                    const isDark = luminance < 0.5;
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.invokeNative) {
                        window.webkit.messageHandlers.invokeNative.postMessage({
                            action: 'themeChanged',
                            r: r / 255.0,
                            g: g / 255.0,
                            b: b / 255.0,
                            hex: hex,
                            isDark: isDark
                        });
                    }
                } catch (_) {}
            }

            function scheduleSync() {
                if (debounceTimer) clearTimeout(debounceTimer);
                debounceTimer = setTimeout(syncTheme, 60);
            }

            const observer = new MutationObserver(scheduleSync);

            function startObserving() {
                if (document.hidden) return;
                try {
                    const attrOpts = { attributes: true, attributeFilter: ['class', 'style', 'data-theme', 'data-color-mode'] };
                    if (document.documentElement) observer.observe(document.documentElement, attrOpts);
                    if (document.body) observer.observe(document.body, attrOpts);
                    if (document.head) observer.observe(document.head, { childList: true, subtree: false });
                    const root = document.getElementById('root');
                    if (root) observer.observe(root, { attributes: true, childList: true, attributeFilter: ['class', 'style', 'data-theme'] });
                } catch (_) {}
                syncTheme();
                setTimeout(syncTheme, 400);
                setTimeout(syncTheme, 1200);
            }

            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', startObserving);
            } else {
                startObserving();
            }
            document.addEventListener('visibilitychange', () => {
                observer.disconnect();
                clearTimeout(debounceTimer);
                if (!document.hidden) startObserving();
            });
            window.addEventListener('load', syncTheme);
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }

    /// Reuse unfiltered queue responses already fetched by the signed-in workbench.
    /// Do not inspect request headers or transfer credentials or item identities.
    static var queueUserScript: WKUserScript {
        let js = """
        (() => {
          const original = window.fetch;
          const endpoint = location.origin + '/api/v1/queue/default/status';
          window.fetch = function(...args) {
            const request = original.apply(this, args);
            const input = args[0];
            const url = typeof input === 'string' ? input : (input?.url ?? input?.href);
            if (typeof url !== 'string' || !url.endsWith('/api/v1/queue/default/status')) return request;
            request.then(response => {
              if (!response.ok || response.url !== endpoint || Number(response.headers.get('Content-Length')) > 131072) return;
              return response.clone().json().then(({queue}) => {
                const {in_progress, pending, completed} = queue;
                if (![in_progress,pending,completed].every(n => Number.isSafeInteger(n) && n >= 0)) return;
                window.webkit.messageHandlers.invokeNative.postMessage({
                  action:'queueSnapshot', queue:{in_progress,pending,completed}
                });
              });
            }).catch(() => {});
            return request;
          };
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }
}
