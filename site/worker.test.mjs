import assert from "node:assert/strict";
import { test } from "node:test";
import worker from "./worker.mjs";

const product = "https://rcapture.rbrain.ai";
const legacyProduct = "https://framecapture.rbrain.ai";
const catalog = "https://apps.rbrain.ai/catalog";
const fixtures = new Map([["branding/rCapture-mark-v1.png", "rC mark"], ["branding/rBug-mark-v1.png", "rB mark"]]);
const get = async key => fixtures.has(key) ? { size: fixtures.get(key).length, body: fixtures.get(key) } : null;
const env = { DOWNLOADS: { get, head: get } };
const request = (url, method = "GET") => worker.fetch(new Request(url, { method }), env);

test("pending installer is clear and source is labeled as a developer build", async () => {
    for (const url of [product, catalog]) {
        const page = await request(url);
        assert.equal(page.status, 200);
        const body = await page.text();
        assert.match(body, /Mac installer pending/);
        assert.match(body, /source code on GitHub requires Xcode/);
        assert.match(body, /Build from source/);
        assert.doesNotMatch(body, /Download source|archive\/refs/);
        assert.ok(!body.includes(`href="${product}/rCapture.dmg"`));
    }
    assert.equal((await request(product + "/download")).status, 404);
    assert.equal((await request("https://apps.rbrain.ai/")).status, 404);
    assert.equal((await request(product + "/icon.png")).headers.get("content-type"), "image/png");
});

test("a published installer is downloadable from both pages", async () => {
    fixtures.set("rCapture.dmg", "installer");
    try {
        for (const url of [product, catalog]) {
            assert.ok((await (await request(url)).text()).includes(`href="${product}/rCapture.dmg">Download for Mac`));
        }
        for (const path of ["/rCapture.dmg", "/download"]) {
            const download = await request(product + path);
            assert.equal(download.headers.get("content-disposition"), 'attachment; filename="rCapture.dmg"');
            assert.equal(await download.text(), "installer");
            const head = await request(product + path, "HEAD");
            assert.equal(head.headers.get("content-disposition"), 'attachment; filename="rCapture.dmg"');
            assert.equal(await head.text(), "");
        }
    } finally {
        fixtures.delete("rCapture.dmg");
    }
});

test("public demo assets are allowlisted to the product host and support HEAD", async () => {
    const name = "framecapture-markup-window.webp";
    fixtures.set(name, "demo");
    try {
        const asset = await request(product + "/media/" + name);
        assert.equal(asset.headers.get("content-type"), "image/webp");
        assert.equal(await asset.text(), "demo");
        const head = await request(product + "/media/" + name, "HEAD");
        assert.equal(head.headers.get("content-length"), "4");
        assert.equal(await head.text(), "");
        assert.equal((await request("https://apps.rbrain.ai/media/" + name)).status, 404);
        assert.equal((await request(product + "/media/private.webp")).status, 404);
    } finally {
        fixtures.delete(name);
    }
});

test("software update feed and immutable archives are served only on the product host", async () => {
    const feed = "updates/appcast.xml";
    const archives = ["updates/FrameCapture-0.1.7-20.dmg", "updates/rCapture-0.1.10-24.dmg"];
    fixtures.set(feed, "<rss/>");
    for (const archive of archives) fixtures.set(archive, "signed release");
    try {
        const appcast = await request(product + "/" + feed);
        assert.match(appcast.headers.get("content-type"), /application\/rss\+xml/);
        assert.equal(appcast.headers.get("cache-control"), "no-cache");
        assert.equal(await appcast.text(), "<rss/>");
        const legacyAppcast = await request(legacyProduct + "/" + feed);
        assert.equal(legacyAppcast.status, 200);
        assert.equal(await legacyAppcast.text(), "<rss/>");
        for (const archive of archives) {
            const update = await request(product + "/" + archive);
            assert.match(update.headers.get("cache-control"), /immutable/);
            assert.equal(await update.text(), "signed release");
            assert.equal(await (await request(product + "/" + archive, "HEAD")).text(), "");
            assert.equal((await request("https://apps.rbrain.ai/" + archive)).status, 404);
        }
        assert.equal((await request(product + "/updates/other.dmg")).status, 404);
    } finally {
        fixtures.delete(feed);
        for (const archive of archives) fixtures.delete(archive);
    }
});

test("RBrain serves the product subpage without claiming sibling or homepage paths", async () => {
    for (const path of ["/rcapture", "/rcapture/", "/framecapture", "/framecapture/"]) {
        const page = await request("https://rbrain.ai" + path);
        assert.equal(page.status, 200);
        const html = await page.text();
        assert.match(html, /Meet <mark>rCapture<\/mark>/);
        assert.match(html, /rel="canonical" href="https:\/\/rbrain\.ai\/rcapture"/);
        assert.match(html, /src="https:\/\/rcapture\.rbrain\.ai\/media\//);
    }
    for (const path of ["/", "/framecapture-other", "/framecapture/download", "/updates/appcast.xml"]) {
        assert.equal((await request("https://rbrain.ai" + path)).status, 404);
    }
});

test("the catalog uses RBrain branding and links to the rBug package and install guide", async () => {
    const response = await request(catalog);
    const html = await response.text();
    assert.match(html, /rel="icon" href="https:\/\/rbrain\.ai\/favicon\.svg"/);
    assert.match(html, /<img src="https:\/\/rbrain\.ai\/favicon\.svg" alt="">rBrain Apps/);
    assert.match(response.headers.get("content-security-policy"), /img-src[^;]+https:\/\/rbrain\.ai/);
    assert.match(html, /github\.com\/ramybarsoum\/rCapture/);
    assert.match(html, /<img src="https:\/\/rcapture\.rbrain\.ai\/rbug-icon\.png" alt=""><h2><a href="https:\/\/rbrain\.ai\/rbug">rBug<\/a><\/h2>/);
    assert.match(html, /href="https:\/\/github\.com\/ramybarsoum\/rBug\/releases\/latest\/download\/rbug\.tgz">Download npm package/);
    assert.match(html, /href="https:\/\/github\.com\/ramybarsoum\/rBug#install">Install guide/);
    assert.doesNotMatch(html, /Release pending/);
    assert.doesNotMatch(html, /github\.com\/ramybarsoum\/bug-app/);
    const productPage = await (await request(product)).text();
    assert.match(productPage, /rel="icon" href="https:\/\/rcapture\.rbrain\.ai\/rcapture-icon\.png"/);
    assert.match(html, /<img src="https:\/\/rcapture\.rbrain\.ai\/rcapture-icon\.png" alt=""><h2>/);
});

test("the product host serves both rBrain family marks", async () => {
    for (const [path, mark] of [["/rcapture-icon.png", "rC mark"], ["/icon.png", "rC mark"], ["/rbug-icon.png", "rB mark"]]) {
        const page = await request(product + path);
        assert.equal(page.status, 200);
        assert.equal(page.headers.get("content-type"), "image/png");
        assert.equal(await page.text(), mark);
        const head = await request(product + path, "HEAD");
        assert.equal(head.headers.get("content-length"), String(mark.length));
        assert.equal(await head.text(), "");
        assert.equal((await request("https://apps.rbrain.ai" + path)).status, 404);
    }
});
