// Link previews (docs/protocol.md "Link previews"): a page's title, description and image, fetched
// for the sender when they type a link. The server sees the URL; never the message it's in.

export interface Preview {
  url: string;
  title: string;
  description?: string;
  siteName?: string;
  /** The image, base64, at most MAX_IMAGE_BYTES; the app re-encodes it as an encrypted thumbnail. */
  image?: string;
  imageType?: string;
}

const MAX_HTML_BYTES = 1024 * 1024;
const MAX_IMAGE_BYTES = 2 * 1024 * 1024;
const TIMEOUT_MS = 6000;
// Many sites (Amazon among them) answer chat-app preview bots with the page's tags and turn
// generic bots away. Signal sends a WhatsApp-style agent for the same reason.
const USER_AGENT = "WhatsApp/2.24 FamChat-LinkPreview (+https://famchat.dev)";
// Instagram and Facebook show a post's tags only to their own crawler.
const META_AGENT = "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)";
const META = /(^|\.)(instagram\.com|facebook\.com|fb\.watch|threads\.(net|com))$/i;
const TIKTOK = /(^|\.)tiktok\.com$/i;

const YOUTUBE = /^(?:www\.|m\.|music\.)?youtube\.com$|^youtu\.be$/i;

/** Hosts a preview never fetches: loopback, private and link-local addresses, and bare names. */
function blockedHost(host: string): boolean {
  const h = host.replace(/^\[|\]$/g, "").toLowerCase();
  if (h === "localhost" || h.endsWith(".localhost") || h.endsWith(".local") || h.endsWith(".internal")) return true;
  if (!h.includes(".") && !h.includes(":")) return true;
  if (h.includes(":")) return true; // IPv6 literals: no previews
  const m = h.match(/^(\d+)\.(\d+)\.(\d+)\.(\d+)$/);
  if (!m) return false;
  const [a, b] = [Number(m[1]), Number(m[2])];
  return a === 0 || a === 10 || a === 127 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127) || a >= 224;
}

function webUrl(raw: string): URL | null {
  let u: URL;
  try {
    u = new URL(raw);
  } catch {
    return null;
  }
  if ((u.protocol !== "https:" && u.protocol !== "http:") || blockedHost(u.hostname)) return null;
  return u;
}

async function get(fetcher: typeof fetch, url: string, accept: string, agent = USER_AGENT): Promise<Response | null> {
  try {
    const res = await fetcher(url, {
      headers: { "user-agent": agent, accept, "accept-language": "en" },
      redirect: "follow",
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    return res.ok ? res : null;
  } catch {
    return null;
  }
}

/** [res]'s body when it's at most [max] bytes; with [truncate], its first [max] bytes otherwise. */
async function readCapped(res: Response, max: number, truncate = false): Promise<Uint8Array | null> {
  const reader = res.body?.getReader();
  if (!reader) return null;
  const parts: Uint8Array[] = [];
  let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    if (n + value.length > max) {
      await reader.cancel().catch(() => {});
      if (!truncate) return null;
      parts.push(value.subarray(0, max - n));
      n = max;
      break;
    }
    n += value.length;
    parts.push(value);
  }
  const out = new Uint8Array(n);
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

const ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };

function decode(s: string): string {
  return s
    .replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (all, e: string) => {
      if (e[0] === "#") {
        const code = e[1].toLowerCase() === "x" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
        return Number.isFinite(code) && code > 0 && code < 0x110000 ? String.fromCodePoint(code) : all;
      }
      return ENTITIES[e.toLowerCase()] ?? all;
    })
    .replace(/\s+/g, " ")
    .trim();
}

/** The value of attribute [name] in [tag]: quoted either way, or bare. */
function attr(tag: string, name: string): string | undefined {
  const m = tag.match(new RegExp(`\\s${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s"'>]+))`, "i"));
  return m ? m[1] ?? m[2] ?? m[3]?.replace(/\/$/, "") : undefined;
}

/** The content of the first <meta> whose property or name is one of [keys]. */
function meta(html: string, ...keys: string[]): string | undefined {
  for (const tag of html.match(/<meta\b[^>]*>/gi) ?? []) {
    const key = (attr(tag, "property") ?? attr(tag, "name"))?.toLowerCase();
    if (!key || !keys.includes(key)) continue;
    const v = attr(tag, "content");
    if (v && decode(v)) return decode(v);
  }
  return undefined;
}

function clip(s: string | undefined, max: number): string | undefined {
  if (!s) return undefined;
  return [...s].length > max ? [...s].slice(0, max - 1).join("") + "…" : s;
}

async function image(fetcher: typeof fetch, src: string | undefined, base: URL): Promise<Pick<Preview, "image" | "imageType">> {
  if (!src) return {};
  let u: URL | null;
  try {
    u = webUrl(new URL(src, base).href);
  } catch {
    u = null;
  }
  if (!u) return {};
  // The app decodes these; asking first keeps CDNs from picking AVIF.
  const res = await get(fetcher, u.href, "image/jpeg,image/png,image/webp,image/gif;q=0.9,image/*;q=0.5");
  const type = res?.headers.get("content-type")?.split(";")[0].trim().toLowerCase();
  if (!res || !type?.startsWith("image/") || type === "image/svg+xml") return {};
  const bytes = await readCapped(res, MAX_IMAGE_BYTES);
  if (!bytes || bytes.length === 0) return {};
  let bin = "";
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return { image: btoa(bin), imageType: type };
}

/** A preview of [raw], or null when it isn't a public web page with at least a title. */
export async function linkPreview(raw: string, fetcher: typeof fetch = fetch): Promise<Preview | null> {
  const url = webUrl(raw);
  if (!url) return null;

  if (YOUTUBE.test(url.hostname)) {
    const res = await get(fetcher, `https://www.youtube.com/oembed?format=json&url=${encodeURIComponent(url.href)}`, "application/json");
    const j = res ? await res.json<Record<string, unknown>>().catch(() => null) : null;
    if (!j || typeof j.title !== "string") return null;
    return {
      url: url.href,
      title: clip(decode(j.title), 200)!,
      description: typeof j.author_name === "string" ? clip(j.author_name, 300) : undefined,
      siteName: "YouTube",
      ...(await image(fetcher, typeof j.thumbnail_url === "string" ? j.thumbnail_url : undefined, url)),
    };
  }

  return (await fromPage(url, fetcher)) ?? fromLink(url);
}

// A bot check or block page, not the page asked for.
const BOT_WALL = /^(robot or human|access denied|access to this page has been denied|just a moment|attention required|let us know you'?re not a robot|are you a (robot|human)|pardon our interruption|security check|request blocked|error page\b)/i;

/** The page's own preview: its Open Graph tags, or its <title>. */
async function fromPage(url: URL, fetcher: typeof fetch): Promise<Preview | null> {
  const res = await get(fetcher, url.href, "text/html,application/xhtml+xml", META.test(url.hostname) ? META_AGENT : USER_AGENT);
  if (!res || !(res.headers.get("content-type") ?? "").includes("html")) return null;
  // The tags are in <head>, well inside the first megabyte even of the biggest pages (CNN: 8 MB).
  const bytes = await readCapped(res, MAX_HTML_BYTES, true);
  if (!bytes) return null;
  const html = new TextDecoder().decode(bytes);
  const finalUrl = webUrl(res.url || url.href) ?? url;
  let title = meta(html, "og:title", "twitter:title") ??
    (html.match(/<title[^>]*>([^<]*)<\/title>/i)?.[1] ? decode(html.match(/<title[^>]*>([^<]*)<\/title>/i)![1]) : undefined);
  if (!title || BOT_WALL.test(title)) return null;
  const tiktok = TIKTOK.test(finalUrl.hostname);
  // TikTok titles every video "Watch the full video now! TikTok · <creator>": keep the creator.
  if (tiktok) title = title.match(/TikTok\s*·\s*(.+)$/)?.[1]?.trim() || title;
  const amazon = /(^|\.)amazon\.[a-z.]+$/i.test(finalUrl.hostname);
  const imageSrc = meta(html, "og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src") ??
    (amazon ? html.match(/data-old-hires\s*=\s*"(https:[^"]+)"/i)?.[1] ??
      html.match(/id\s*=\s*"landingImage"[^>]*\bsrc\s*=\s*"(https:[^"]+)"/i)?.[1] : undefined);
  return {
    // The link as shared, not where it redirected (short links like vm.tiktok.com): the app only
    // shows a preview whose URL is in the message.
    url: url.href,
    title: clip(title, 200)!,
    description: clip(meta(html, "og:description", "twitter:description", "description"), 300),
    siteName: clip(meta(html, "og:site_name") ?? (amazon ? "Amazon" : tiktok ? "TikTok" : undefined), 80),
    ...(await image(fetcher, imageSrc ? decode(imageSrc) : undefined, finalUrl)),
  };
}

// Stores that turn the server away (bot checks on datacenter addresses), by registered domain.
const STORES: Record<string, string> = {
  "walmart.com": "Walmart", "homedepot.com": "The Home Depot", "lowes.com": "Lowe's", "bestbuy.com": "Best Buy",
  "etsy.com": "Etsy", "ebay.com": "eBay", "target.com": "Target", "kohls.com": "Kohl's", "wayfair.com": "Wayfair",
  "macys.com": "Macy's", "samsclub.com": "Sam's Club", "chewy.com": "Chewy", "costco.com": "Costco",
};

/** For a store page the server can't fetch: a card with the product name from the link, if it has one. */
function fromLink(url: URL): Preview | null {
  const site = STORES[url.hostname.toLowerCase().replace(/^(www|m)\./, "")];
  if (!site) return null;
  let best: string[] = [];
  for (const segment of url.pathname.split("/")) {
    let s: string;
    try {
      s = decodeURIComponent(segment);
    } catch {
      continue;
    }
    // Words, minus extensions and ids ("…-w001234567.html", "6447382.p").
    const words = s.replace(/\.(html?|jsp|p)$/i, "").split(/[-_+\s]+/).filter((w) => w && !/^[a-z]{0,3}\d{5,}$/i.test(w));
    const letters = (ws: string[]) => ws.join("").replace(/[^\p{L}]/gu, "").length;
    if (words.length >= 2 && letters(words) > letters(best)) best = words;
  }
  if (best.join("").replace(/[^\p{L}]/gu, "").length < 8) return null;
  const name = best.join(" ");
  return { url: url.href, title: clip(name[0].toUpperCase() + name.slice(1), 200)!, siteName: site };
}
