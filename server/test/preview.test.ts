import { beforeEach, describe, expect, it } from "vitest";
import { linkPreview } from "../src/lib/preview";
import { api } from "./chat-helpers";
import { insertUserWithDevice, resetDb } from "./helpers";

type Route = { status?: number; type?: string; body: string | Uint8Array };

/** A fetch that answers from [routes] by URL prefix and records what was asked. */
function fakeWeb(routes: Record<string, Route>) {
  const asked: string[] = [];
  const fetcher = (async (input: RequestInfo | URL) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    asked.push(url);
    const hit = Object.entries(routes).find(([k]) => url.startsWith(k));
    if (!hit) return new Response("nope", { status: 404 });
    const r = hit[1];
    return new Response(r.body, { status: r.status ?? 200, headers: { "content-type": r.type ?? "text/html; charset=utf-8" } });
  }) as typeof fetch;
  return { fetcher, asked };
}

const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 1, 2, 3]);

describe("linkPreview", () => {
  it("YouTube links (shorts too) use YouTube's oEmbed: title, channel and thumbnail", async () => {
    const web = fakeWeb({
      "https://www.youtube.com/oembed": {
        type: "application/json",
        body: JSON.stringify({ title: "Cat jumps", author_name: "Cats Inc", thumbnail_url: "https://i.ytimg.com/vi/x/hq.jpg" }),
      },
      "https://i.ytimg.com/": { type: "image/jpeg", body: jpeg },
    });
    const p = await linkPreview("https://youtube.com/shorts/DAAG0qf4d6I?is=h2lF", web.fetcher);
    expect(p).toMatchObject({ title: "Cat jumps", description: "Cats Inc", siteName: "YouTube", imageType: "image/jpeg" });
    expect(Uint8Array.from(atob(p!.image!), (ch) => ch.charCodeAt(0))).toEqual(jpeg);
    expect(web.asked[0]).toContain(encodeURIComponent("https://youtube.com/shorts/DAAG0qf4d6I"));
  });

  it("other pages: Open Graph tags, entities decoded, relative image made absolute", async () => {
    const web = fakeWeb({
      "https://shop.example/item": {
        body: `<html><head><title>Fallback</title>
          <meta property="og:title" content="Garden &amp; Hose" />
          <meta content="A very long hose" name="description">
          <meta property="og:site_name" content="Shop">
          <meta property="og:image" content="/img/hose.jpg"></head></html>`,
      },
      "https://shop.example/img/hose.jpg": { type: "image/jpeg", body: jpeg },
    });
    const p = await linkPreview("https://shop.example/item", web.fetcher);
    expect(p).toMatchObject({ title: "Garden & Hose", description: "A very long hose", siteName: "Shop" });
    expect(p!.image).toBeDefined();
  });

  it("Amazon pages without Open Graph: the title and the product image", async () => {
    const web = fakeWeb({
      "https://www.amazon.com/dp/B0": {
        body: `<html><head><title>Amazon.com: Kettle, 1.7L : Home</title></head><body>
          <img id="landingImage" data-old-hires="https://m.media-amazon.com/images/I/k.jpg" src="https://m.media-amazon.com/images/I/k._SX300_.jpg"></body></html>`,
      },
      "https://m.media-amazon.com/images/I/k.jpg": { type: "image/jpeg", body: jpeg },
    });
    const p = await linkPreview("https://www.amazon.com/dp/B0", web.fetcher);
    expect(p).toMatchObject({ title: "Amazon.com: Kettle, 1.7L : Home", siteName: "Amazon" });
    expect(p!.image).toBeDefined();
  });

  it("a page without an image still previews; an image that isn't one is dropped", async () => {
    const web = fakeWeb({
      "https://blog.example/": { body: `<title>Just text</title><meta property="og:image" content="https://blog.example/x">` },
      "https://blog.example/x": { type: "text/html", body: "<html>" },
    });
    const p = await linkPreview("https://blog.example/", web.fetcher);
    expect(p).toMatchObject({ title: "Just text" });
    expect(p!.image).toBeUndefined();
  });

  it("a link that redirects keeps the shared URL (the app only shows a preview whose URL is in the text)", async () => {
    const fetcher = (async (input: RequestInfo | URL) => {
      const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
      if (url.startsWith("https://vm.tiktok.com/")) {
        const res = new Response(
          `<meta property="og:title" content="Watch the full video now! TikTok · Zach King"/>
           <meta property="og:image" content="/img/card.jpeg"/>`,
          { headers: { "content-type": "text/html" } },
        );
        Object.defineProperty(res, "url", { value: "https://www.tiktok.com/@zachking/video/6768504823336815877?_r=1" });
        return res;
      }
      if (url === "https://www.tiktok.com/img/card.jpeg") return new Response(jpeg, { headers: { "content-type": "image/jpeg" } });
      return new Response("nope", { status: 404 });
    }) as typeof fetch;
    const p = await linkPreview("https://vm.tiktok.com/ZMabc123/", fetcher);
    expect(p).toMatchObject({ url: "https://vm.tiktok.com/ZMabc123/", title: "Zach King", siteName: "TikTok" });
    expect(p!.image).toBeDefined(); // resolved against where the page really was
  });

  it("Instagram and Facebook are asked with Facebook's crawler agent (they show it the post's tags)", async () => {
    const agents: string[] = [];
    const fetcher = (async (input: RequestInfo | URL, init?: RequestInit) => {
      agents.push(new Headers(init?.headers).get("user-agent") ?? "");
      return new Response(`<meta property="og:title" content="Just An Egg on Instagram: &quot;Hi&quot;">`, {
        headers: { "content-type": "text/html" },
      });
    }) as typeof fetch;
    expect(await linkPreview("https://www.instagram.com/p/BsOGulcndj-/", fetcher)).toMatchObject({ title: 'Just An Egg on Instagram: "Hi"' });
    expect(agents[0]).toMatch(/^facebookexternalhit/);
  });

  it("unquoted attribute values (Imgur writes them that way)", async () => {
    const web = fakeWeb({
      "https://imgur.com/gallery/x": {
        body: `<meta property=og:title content="A dog" data-react-helmet=true /><meta property=og:image content=https://i.imgur.com/x.jpg data-react-helmet=true />`,
      },
      "https://i.imgur.com/x.jpg": { type: "image/jpeg", body: jpeg },
    });
    const p = await linkPreview("https://imgur.com/gallery/x", web.fetcher);
    expect(p).toMatchObject({ title: "A dog" });
    expect(p!.image).toBeDefined();
  });

  it("pages over the HTML cap still preview from their first megabyte (Walmart, CNN, Wikipedia)", async () => {
    const big = `<meta property="og:title" content="Big page">` + "x".repeat(3 * 1024 * 1024);
    const web = fakeWeb({ "https://news.example/": { body: big } });
    expect(await linkPreview("https://news.example/", web.fetcher)).toMatchObject({ title: "Big page" });
  });

  it("bot checks aren't previews", async () => {
    for (const title of ["Robot or human?", "Access Denied", "Just a moment...", "Let us know you're not a robot - Sam's Club"]) {
      const web = fakeWeb({ "https://blocked.example/": { body: `<title>${title}</title>` } });
      expect(await linkPreview("https://blocked.example/", web.fetcher), title).toBeNull();
    }
  });

  it("stores that turn the server away get a card from the product name in the link", async () => {
    const blocked = fakeWeb({
      "https://www.walmart.com/": { body: `<title>Robot or human?</title>` },
      "https://www.homedepot.com/": { status: 403, body: "Access Denied" },
    });
    expect(await linkPreview("https://www.walmart.com/ip/Great-Value-Whole-Vitamin-D-Milk-Gallon-128-fl-oz/10450114", blocked.fetcher))
      .toEqual({ url: "https://www.walmart.com/ip/Great-Value-Whole-Vitamin-D-Milk-Gallon-128-fl-oz/10450114", title: "Great Value Whole Vitamin D Milk Gallon 128 fl oz", siteName: "Walmart" });
    expect(await linkPreview("https://www.homedepot.com/p/DEWALT-20V-MAX-Cordless-Drill-DCD771C2/204279858", blocked.fetcher))
      .toMatchObject({ title: "DEWALT 20V MAX Cordless Drill DCD771C2", siteName: "The Home Depot" });
    expect(await linkPreview("https://www.bestbuy.com/site/apple-airpods-pro-2/6447382.p?skuId=6447382", blocked.fetcher))
      .toMatchObject({ title: "Apple airpods pro 2", siteName: "Best Buy" });
    expect(await linkPreview("https://www.etsy.com/listing/1234567890/handmade-ceramic-mug-with-cat", blocked.fetcher))
      .toMatchObject({ title: "Handmade ceramic mug with cat", siteName: "Etsy" });
    // Nothing worth showing in the link: no card.
    expect(await linkPreview("https://www.ebay.com/itm/286019395634", blocked.fetcher)).toBeNull();
    expect(await linkPreview("https://www.walmart.com/", blocked.fetcher)).toBeNull();
  });

  it("images are asked for in formats the app decodes", async () => {
    const accepts: string[] = [];
    const fetcher = (async (input: RequestInfo | URL, init?: RequestInit) => {
      const url = String(input instanceof Request ? input.url : input);
      if (url.endsWith(".avif")) {
        accepts.push(new Headers(init?.headers).get("accept") ?? "");
        return new Response(jpeg, { headers: { "content-type": "image/jpeg" } });
      }
      return new Response(`<meta property="og:title" content="Oil"><meta property="og:image" content="/i.avif">`, { headers: { "content-type": "text/html" } });
    }) as typeof fetch;
    await linkPreview("https://www.costco.com/oil.html", fetcher);
    expect(accepts[0]).toMatch(/^image\/jpeg,image\/png,image\/webp/);
  });

  it("refuses non-web schemes, local addresses and pages with nothing to show", async () => {
    const web = fakeWeb({ "https://empty.example/": { body: "<html></html>" } });
    for (const u of ["ftp://x.io/", "javascript:alert(1)", "http://localhost/", "http://127.0.0.1/", "http://10.0.0.2/", "http://[::1]/", "https://empty.example/"]) {
      expect(await linkPreview(u, web.fetcher), u).toBeNull();
    }
  });
});

describe("GET /api/preview", () => {
  beforeEach(resetDb);
  it("needs auth and a url", async () => {
    const u = await insertUserWithDevice();
    expect((await api(u.accessToken, "GET", "/preview")).status).toBe(400);
    expect((await api("nope", "GET", "/preview?url=https%3A%2F%2Fx.io")).status).toBe(401);
  });
});
