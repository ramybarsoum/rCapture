const productOrigin = "https://rcapture.rbrain.ai";
const mainProductURL = "https://rbrain.ai/rcapture";
const rbugPageURL = "https://rbrain.ai/rbug";
const slackInstall = "https://rbug.rbrain.ai/slack/add";
const catalogOrigin = "https://apps.rbrain.ai/catalog";
const rbugSource = "https://github.com/ramybarsoum/rBug";
const rbugDownload = rbugSource + "/releases/latest/download/rbug.tgz";
const rbrainIcon = "https://rbrain.ai/favicon.svg";
const source = "https://github.com/ramybarsoum/rCapture";
const captureIcon = productOrigin + "/rcapture-icon.png";
const rbugIcon = productOrigin + "/rbug-icon.png";
const productIcons = {
    "/rcapture-icon.png": "branding/rCapture-mark-v1.png",
    "/icon.png": "branding/rCapture-mark-v1.png",
    "/rbug-icon.png": "branding/rBug-mark-v1.png"
};
const installer = "rCapture.dmg";
const demoImages = {
    "/media/design-review-capture.webp": "design-review-capture.webp",
    "/media/design-review-markup.webp": "design-review-markup.webp",
    "/media/framecapture-markup-window.webp": "framecapture-markup-window.webp"
};

const styles = `
:root{
    color-scheme:light;--page:#fcfcfc;--ink:#1c1c1c;--mute:#6f6e77;--line:#e9e8ea;
    --field:#fff;--band:#f5f5f5;--disc:#7170ff;--sun:#c9c8ff;
    --sans:Satoshi,Inter,system-ui,sans-serif;--serif:"Instrument Serif",Georgia,serif;
    --mono:"JetBrains Mono",ui-monospace,monospace;
}
@media(prefers-color-scheme:dark){
    :root{color-scheme:dark;--page:#141414;--ink:#f5f5f5;--mute:#b4b4b4;--line:#ffffff1f;--field:#1c1c1c;--band:#181818;--sun:#4b4a99}
}
*,*::before,*::after{box-sizing:border-box}
body{margin:0;background:var(--page);color:var(--ink);font:16px/1.55 var(--sans);-webkit-font-smoothing:antialiased}
a{color:inherit}a:focus-visible{outline:2px solid var(--disc);outline-offset:4px}
h1,h2,h3,p,figure{margin:0}em{font-family:var(--serif);font-weight:400}
.wrap{width:min(1120px,calc(100% - 64px));margin-inline:auto}
header{border-bottom:1px solid var(--line)}
nav,.brand,.navlinks,.actions,.release-meta,.shortcut,.card-heading{
    display:flex;align-items:center
}
nav{min-height:70px;justify-content:space-between;gap:12px}
.brand,.navlinks a{text-decoration:none}
.brand{gap:9px;font-size:15px;font-weight:750;white-space:nowrap}
.brand img{width:33px;height:33px}
.navlinks{gap:clamp(10px,2.5vw,28px);font-size:13px;color:var(--mute)}
.navlinks a:hover{color:var(--ink)}
.navlinks .nav-pill{border-radius:999px;background:var(--ink);color:var(--page);padding:5px 12px;font-weight:720;text-transform:uppercase;letter-spacing:.06em}
.navlinks .nav-pill:hover{color:var(--page)}
.eyebrow,.status,.caption{font:500 11px/1.4 var(--mono);letter-spacing:.075em;text-transform:uppercase}
.eyebrow,.caption{color:var(--mute)}
h1{font-size:clamp(57px,6.3vw,91px);letter-spacing:-.073em;line-height:.91;font-weight:780;margin-top:16px}
h1 em{display:block;font-size:1.11em;letter-spacing:-.045em;line-height:.94}
.lede{max-width:36ch;font-size:clamp(16px,1.5vw,19px);color:var(--mute);margin-top:23px}
.actions{margin-top:26px;gap:10px;flex-wrap:wrap}
.button,.status{display:inline-flex;align-items:center;justify-content:center;min-height:44px;border-radius:999px;padding:9px 17px;text-decoration:none;font-weight:700}
.primary{background:var(--disc);color:#101035}
.primary:hover{background:var(--sun);color:var(--ink)}
.secondary{border:1px solid var(--line);background:var(--field)}
.secondary:hover{border-color:var(--disc)}
.status{background:var(--band);border:1px solid var(--line);gap:8px;color:var(--ink)}
.status::before{content:"";width:7px;height:7px;background:var(--disc);border-radius:50%}
.release-status{color:var(--mute);margin-top:11px;font-size:13px;max-width:38ch}
.release-meta{color:var(--mute);font-size:13px;gap:10px;margin-top:12px;flex-wrap:wrap}
.shortcuts{display:grid;grid-template-columns:repeat(3,1fr);padding-block:19px;gap:12px}
.shortcut{gap:10px;font-size:14px}
kbd{background:var(--field);border:1px solid var(--line);border-radius:6px;padding:4px 7px;font:500 12px/1.4 var(--mono);white-space:nowrap}
.card{background:var(--field);border:1px solid var(--line);padding:25px;border-radius:22px}
.card h2{font-size:23px;letter-spacing:-.042em;line-height:1.12;margin-bottom:8px}
.card p:not(.release-status){color:var(--mute);font-size:15px}
footer{border-top:1px solid var(--line);color:var(--mute);font-size:13px}
.footer-content{display:flex;gap:13px;justify-content:space-between;flex-wrap:wrap;padding-block:23px 33px}
.catalog-intro{padding-block:clamp(50px,9vw,110px) 40px}
.catalog-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,320px),1fr));gap:16px;padding-bottom:72px}
.card-heading{gap:12px;margin-bottom:10px}.card-heading h2{margin:0}.card-heading img{width:54px;height:54px}
@media(max-width:780px){
    .wrap{width:calc(100% - 36px)}
}
@media(max-width:465px){
    nav{min-height:62px}.navlinks{gap:11px;font-size:12px}
    .brand{font-size:13px;gap:4px}.brand img{width:27px;height:27px}
    .shortcuts{grid-template-columns:1fr;gap:10px}
    h1{font-size:clamp(52px,15vw,68px)}
}
.hero{width:min(1370px,calc(100% - 68px));padding:24px 0 32px;margin-inline:auto}
.hero h1{font-family:var(--sans);text-align:center;text-transform:uppercase;font-size:clamp(37px,7.4vw,106px);font-weight:900;letter-spacing:-.045em;line-height:.84;margin:0}
.hero mark{color:inherit;background:linear-gradient(transparent 56%,var(--sun) 56%,var(--sun) 91%,transparent 91%)}
.demo{padding:0;margin:12px 0 0;border:0;min-inline-size:0;position:relative;text-align:center}
.demo>legend{padding:0;font:500 11px/1.4 var(--mono);letter-spacing:.075em;text-transform:uppercase;color:var(--mute)}
.demo>input{position:absolute;width:1px;height:1px;opacity:0}
.demo>label{display:inline-block;font-size:12px;text-transform:uppercase;font-weight:760;letter-spacing:.06em;padding:8px 11px;border:1px solid var(--line);border-radius:99px;cursor:pointer;color:var(--mute)}
.demo>input:checked+label{background:var(--ink);color:var(--page);border-color:var(--ink)}
.demo>input:focus-visible+label{outline:2px solid var(--disc);outline-offset:3px}
.hero-layout{display:grid;grid-template-columns:minmax(148px,1fr) minmax(0,2.05fr) minmax(148px,1fr);gap:clamp(14px,3vw,55px);align-items:end;margin-top:9px;text-align:left}
.hero-intro,.hero-action{padding-bottom:24px}
.hero-intro strong{font-size:18px;line-height:1.2;display:block;letter-spacing:-.026em}
.hero-intro .lede{margin-top:12px;font-size:clamp(14px,1.16vw,17px)}
.hero-action .actions{margin-top:12px}
.hero-action .release-meta{display:block}
.stage{min-width:0;isolation:isolate;position:relative;display:grid;place-items:center;min-height:clamp(300px,38vw,580px);padding:35px 7%;overflow:hidden}
.stage::before{content:"";position:absolute;z-index:-1;width:92%;aspect-ratio:1;border-radius:50%;background:var(--disc);transform:scale(.96);transition:background .35s,transform .55s cubic-bezier(.2,.8,.2,1)}
#demo-markup:checked~.hero-layout .stage::before{background:var(--sun);transform:scale(1)}
#demo-text:checked~.hero-layout .stage::before{background:color-mix(in srgb,var(--sun) 58%,var(--disc));transform:scale(.91)}
.demo-art{width:100%;min-width:0;border-radius:16px;box-shadow:0 22px 52px #17144344;transform:rotate(-5deg);transition:transform .45s cubic-bezier(.2,.8,.2,1)}
#demo-markup:checked~.hero-layout .demo-art{transform:rotate(-2deg) scale(1.02)}
#demo-text:checked~.hero-layout .demo-art{transform:rotate(1deg) scale(.97)}
.demo-panel{display:none;position:relative;overflow:hidden;background:#efedff;color:#211e39;border-radius:16px}
#demo-capture:checked~.hero-layout .capture-demo,#demo-markup:checked~.hero-layout .markup-demo,#demo-text:checked~.hero-layout .text-demo{display:grid;animation:reveal .38s ease-out both}
@keyframes reveal{from{opacity:.4;translate:0 6px}to{opacity:1;translate:0 0}}
.demo-panel img{width:100%;height:auto;display:block}
.demo-caption{position:absolute;bottom:9px;right:9px;background:#211e39;color:white;border-radius:5px;padding:3px 7px;font:500 10px/1.35 var(--mono)}
.text-demo{min-height:clamp(164px,24vw,320px);align-content:center;padding:22px}
.text-demo p{font:italic clamp(28px,4.5vw,66px)/.94 var(--serif);margin:6px 0 9px}
.app-glimpse{margin-top:28px}
.app-glimpse summary{cursor:pointer;display:list-item;width:fit-content;border:1px solid var(--line);border-radius:99px;padding:9px 17px;background:var(--field);font-size:14px;font-weight:720}
.app-glimpse figure{margin:18px 0 0;animation:reveal .4s ease-out both}
.app-glimpse img{display:block;width:100%;height:auto;border:1px solid var(--line);border-radius:15px;box-shadow:0 16px 46px #1512251c}
.app-glimpse figcaption{font-size:13px;color:var(--mute);margin-top:10px}
.report-preview{background:var(--field);border:1px solid var(--line);padding:clamp(16px,3vw,25px);transform:rotate(-2deg);display:grid;gap:12px}
.report-preview .release-meta{margin:0}
.report-preview strong{font-size:clamp(16px,2.45vw,27px);line-height:1.12}
.report-outcome{border-top:1px solid var(--line);padding-top:9px;font-size:13px;color:var(--mute)}
.report-outcome b{color:var(--ink);display:block}
.setup code{overflow-wrap:anywhere}
.demo-tip{position:absolute;right:1%;top:8%;font:italic clamp(16px,1.9vw,27px)/1 var(--serif);rotate:8deg;color:var(--ink);z-index:1;background:var(--page);padding:4px 8px;border-radius:12px}
.mode-index{border-block:1px solid var(--line)}
.mode-index .shortcuts{justify-items:center}
.mode-index a{text-decoration:none;color:var(--mute)}
.mode-index a:hover{color:var(--ink)}
.story{padding-block:clamp(47px,7vw,100px);border-bottom:1px solid var(--line)}
.story:nth-of-type(odd){background:var(--band)}
.story-grid{display:grid;grid-template-columns:minmax(0,1.06fr) minmax(0,1fr);gap:clamp(22px,7vw,106px);align-items:start}
.story h2,.setup h2,.closing h2{font-size:clamp(38px,5.5vw,75px);font-weight:840;line-height:.96;letter-spacing:-.06em;margin-block:14px 20px}
.story h2 em,.closing h2 em{display:block;font-size:1.09em;letter-spacing:-.042em}
.story p,.steps p,.faq p{color:var(--mute);max-width:52ch}
.story-list{margin:8px 0 0}
.story-list div{border-top:1px solid var(--line);padding:14px 0}
.story-list dt{font-size:16px;font-weight:760}
.story-list dd{margin:3px 0 0;color:var(--mute);font-size:15px}
.steps{display:grid;grid-template-columns:repeat(3,1fr);gap:16px;list-style:none;margin:25px 0 0;padding:0}
.steps h3{font-size:17px;margin-bottom:7px}
.faq{max-width:760px;margin:0 auto}
.faq h2{font-size:clamp(34px,5vw,58px);line-height:1;letter-spacing:-.057em;margin-bottom:22px}
.faq details{padding:15px 0;border-top:1px solid var(--line)}
.faq summary{cursor:pointer;font-weight:750}
.faq p{margin-top:8px}
.closing{text-align:center;padding-block:64px;background:var(--band)}
.closing .actions,.closing .release-meta{justify-content:center}
.closing .release-status{margin-inline:auto}
.visually-hidden{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
@media(max-width:860px){
    .hero{width:calc(100% - 36px)}
    .hero-layout{grid-template-columns:1fr 1fr;align-items:start;gap:16px}
    .stage{grid-row:1;grid-column:1/-1;max-width:476px;width:100%;justify-self:center}
    .hero-intro,.hero-action{padding-bottom:0}
}
@media(max-width:600px){
    .hero-layout,.story-grid,.steps{grid-template-columns:1fr}
    .stage{grid-column:auto;min-height:236px;padding:30px 8%}
    .hero .hero-intro{grid-row:2}
    .hero h1{font-size:clamp(29px,8.65vw,58px)}
    .hero .lede{margin-top:8px}
    .mode-index .shortcuts{justify-items:start}
    .demo-panel{min-height:155px}
}
@media(prefers-reduced-motion:reduce){
    .stage::before,.demo-art,.demo-panel,.app-glimpse figure{transition:none!important;animation:none!important}
}
`;

function document(title, description, body, { catalog = false, name = "rCapture", icon = captureIcon, repository = source, canonical = mainProductURL } = {}) {
    if (catalog) {
        icon = rbrainIcon;
        canonical = catalogOrigin;
    }
    return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${title}</title><meta name="description" content="${description}">
<link rel="canonical" href="${canonical}">
<link rel="icon" href="${icon}" type="${catalog ? "image/svg+xml" : "image/png"}">
<link href="https://api.fontshare.com/v2/css?f[]=satoshi@1&amp;display=swap" rel="stylesheet">
<link href="https://fonts.googleapis.com/css2?family=Instrument+Serif:ital@0;1&amp;family=JetBrains+Mono:wght@500&amp;display=swap" rel="stylesheet">
<style>${styles}</style></head>
<body><header><nav class="wrap" aria-label="Main">
<a class="brand" href="https://rbrain.ai/"><img src="${icon}" alt="">${catalog ? "rBrain Apps" : name}</a>
<div class="navlinks">${catalog ? "" : '<a class="nav-pill" href="#setup">Setup</a>'}${catalog ? `<a href="${mainProductURL}">rCapture</a><a href="${rbugPageURL}">rBug</a>` : `<a href="${catalogOrigin}">Go to Apps</a>`}</div>
</nav></header><main>${body}</main><footer><div class="wrap footer-content">
${catalog ? '<a href="https://rbrain.ai/">rBrain</a>' : `<span>${name} by <a href="https://rbrain.ai/">rBrain</a></span><a href="${repository}/blob/main/LICENSE">MIT license</a>`}
</div></footer></body></html>`;
}

function releaseActions(ready) {
    return ready
        ? `<div class="actions"><a class="button primary" href="${productOrigin}/${installer}">Download for Mac ↓</a><a class="button secondary" href="${source}">Source on GitHub</a></div>
<p class="release-meta">macOS 14 or later · Apple Silicon and Intel · Free</p>`
        : `<div class="actions"><span class="status">Mac installer pending</span><a class="button secondary" href="${source}#build-locally">Build from source</a></div>
<p class="release-status">The source code on GitHub requires Xcode to build. The Mac installer is awaiting Apple notarization.</p>`;
}

function product(ready) {
    return document("rCapture | Screenshots, text, and markup for Mac",
        "Capture screenshots, mark them up, and copy text from images on your Mac. Free and open source.",
        `<section class="hero">
<h1>Meet <mark>rCapture</mark></h1>
<fieldset class="demo">
<legend class="visually-hidden">Try the rCapture demo</legend>
<input type="radio" name="demo" id="demo-capture"><label for="demo-capture">Capture</label>
<input type="radio" name="demo" id="demo-markup" checked><label for="demo-markup">Markup</label>
<input type="radio" name="demo" id="demo-text"><label for="demo-text">Copy text</label>
<div class="hero-layout">
<div class="hero-intro"><strong>Everything on your screen, ready to use.</strong>
<p class="lede">Grab an area, point out a detail, or copy a line you can’t select. rCapture is a free Mac app that keeps your captures on your device.</p></div>
<figure class="stage" aria-label="Capture, markup and text results">
<span class="demo-tip" aria-hidden="true">try the modes ↖</span>
<div class="demo-art">
<div class="demo-panel capture-demo"><img src="${productOrigin}/media/design-review-capture.webp" width="1080" height="650" alt="Original image of a design review note"><span class="demo-caption">Select an area</span></div>
<div class="demo-panel markup-demo"><img src="${productOrigin}/media/design-review-markup.webp" width="1080" height="650" alt="rCapture export with Friday at 10:30 boxed and a Confirm this time label"><span class="demo-caption">Ready for review</span></div>
<div class="demo-panel text-demo"><small class="eyebrow">Recognized text</small><p>Friday, 10:30 AM</p><span class="demo-caption">Copied to clipboard</span></div>
</div></figure>
<div class="hero-action"><p class="eyebrow">Free and open source</p>${releaseActions(ready)}</div>
</div></fieldset></section>
<div class="mode-index"><div class="wrap shortcuts" aria-label="Capture shortcuts">
<a class="shortcut" href="#text-capture"><kbd>⌘⇧2</kbd> Copy text</a>
<a class="shortcut" href="#capture"><kbd>⌘⇧3</kbd> Full screenshot</a>
<a class="shortcut" href="#capture"><kbd>⌘⇧4</kbd> Select an area</a></div></div>
<section class="story" id="capture"><div class="wrap story-grid">
<div><p class="eyebrow">Screenshots and recordings</p><h2>Take the shot.<em>Keep the detail.</em></h2>
<p>Use the full-screen shortcut when context matters. Drag out an area when you need one detail. Either way, rCapture opens the saved image so you can get straight to editing.</p></div>
<dl class="story-list"><div><dt>Area, display, or window</dt><dd>Use a shortcut for the first two, or choose Window from the menu to isolate an app.</dd></div>
<div><dt>Timer and screen recording</dt><dd>Give yourself time to open a menu, or record a walkthrough. Microphone and system audio are optional.</dd></div>
<div><dt>Local capture library</dt><dd>Find an earlier capture, inspect it at actual size, or pin it above other windows for reference.</dd></div></dl>
</div></section>
<section class="story" id="markup"><div class="wrap story-grid">
<div><p class="eyebrow">Markup</p><h2>Point to it.<em>Make it clear.</em></h2>
<p>Open Markup above the screenshot. The tools appear in the same window, so the detail you’re working on stays in view.</p></div>
<dl class="story-list"><div><dt>Guide someone’s eye</dt><dd>Draw a box or line around the part that needs attention. Use redaction to cover sensitive details in the exported copy.</dd></div>
<div><dt>Type right on the image</dt><dd>Place and move labels, then adjust their font, size, color, or background. Edit or undo an annotation before you save.</dd></div>
<div><dt>Save a copy and paste</dt><dd>Keep the original. Save Copy produces a new image and puts it on the clipboard when automatic copying is enabled.</dd></div></dl>
</div><div class="wrap"><details class="app-glimpse"><summary>See the rCapture window</summary>
<figure><img src="${productOrigin}/media/framecapture-markup-window.webp" width="828" height="559" loading="lazy" alt="rCapture on macOS with its capture library, inline markup toolbar, and the design review sample open">
<figcaption>rCapture with the inline markup tools open on the sample shown above.</figcaption></figure>
</details></div></section>
<section class="story" id="text-capture"><div class="wrap story-grid">
<div><p class="eyebrow">On-device text recognition</p><h2>See the words.<em>Use the words.</em></h2>
<p>Copy a line from a screenshot, a scanned page, a slide, or a paused video. On-device recognition turns visible text into something you can edit and paste.</p></div>
<dl class="story-list"><div><dt>1. Press <kbd>⌘⇧2</kbd></dt><dd>Start Text Capture from your keyboard and drag around the words you want.</dd></div>
<div><dt>2. Look for feedback</dt><dd>A thumbs-up confirms the copy, a thumbs-down means no text was copied, and an X marks a canceled selection.</dd></div>
<div><dt>3. Paste with <kbd>⌘V</kbd></dt><dd>rCapture returns focus to the app you were using. Paste into a note, email, or document.</dd></div></dl>
</div></section>
<section class="story setup" id="setup"><div class="wrap">
<p class="eyebrow">Get started</p><h2>Set up once. Capture anytime.</h2>
<ol class="steps"><li class="card"><h3>Install the Mac app</h3><p>Open the disk image and drag the app into Applications. It runs on Apple Silicon and Intel Macs with macOS 14 or later.</p></li>
<li class="card"><h3>Allow screen capture</h3><p>Enable rCapture under Privacy &amp; Security → Screen &amp; System Audio Recording, then quit and reopen the app.</p></li>
<li class="card"><h3>Give rCapture the keys</h3><p>In Keyboard → Keyboard Shortcuts → Screenshots, disable the two macOS shortcuts using ⌘⇧3 and ⌘⇧4. Then reopen rCapture.</p></li></ol>
</div></section>
<section class="story" id="faq"><div class="wrap"><div class="faq">
<h2>Good to know.</h2>
<details><summary>Where do my captures go?</summary><p>Screen captures are stored in rCapture’s local library. Capture, editing, and text recognition work without an account. Sharing through a link is optional and uses a server you configure.</p></details>
<details><summary>Can I use it without an internet connection?</summary><p>Yes. Once installed, screenshots, markup, and text recognition run on the Mac.</p></details>
<details><summary>Why did the Mac screenshot tool open?</summary><p>macOS and rCapture use the same keys for full and area screenshots. Follow the shortcut steps above to give those keys to rCapture. Keep it running to use them.</p></details>
<details><summary>Can I inspect or build the source?</summary><p>Yes. rCapture is MIT-licensed. The repository includes local build instructions and optional self-hosted sharing setup.</p></details>
</div></div></section>
<section class="closing"><div class="wrap"><h2>Ready for your next <em>screenshot.</em></h2>${releaseActions(ready)}</div></section>`);
}

function bugActions() {
    return `<div class="actions"><a class="button primary" href="${slackInstall}">Add to Slack</a>
<a class="button secondary" href="${rbugDownload}">Download npm package</a></div>
<p class="release-meta">Open source · Node.js 20 or later</p>`;
}

function bugProduct() {
    return document("rBug | Bug reports for Slack and Linear",
        "Add a bug report button to your app. Send screenshots to Linear and follow up in Slack.",
        `<section class="hero"><h1>Meet <mark>rBug</mark></h1>
<div class="hero-layout">
<div class="hero-intro"><strong>Give every bug report a place to go.</strong>
<p class="lede">Let users report a bug from inside your app. rBug sends the details and screenshot to Linear and starts a Slack thread for the team.</p></div>
<figure class="stage" aria-label="Example of a bug report and its destinations">
<div class="demo-art report-preview">
<p class="caption">Example bug report</p>
<strong>Export button stays disabled after editing</strong>
<div class="report-outcome"><b>Linear issue</b>Description and screenshot ready for triage</div>
<div class="report-outcome"><b>Slack thread</b>One place for the team to follow up</div>
</div></figure>
<div class="hero-action">${bugActions()}</div></div></section>
<div class="mode-index"><div class="wrap shortcuts"><a href="#workflow">Reporting workflow</a><a href="#setup">Set up rBug</a><a href="${rbugSource}">Source on GitHub</a></div></div>
<section class="story" id="workflow"><div class="wrap story-grid">
<div><h2>From report <em>to resolution.</em></h2><p>Keep the report, the work item, and the conversation connected as your team investigates.</p></div>
<dl class="story-list">
<div><dt>Report from inside the app</dt><dd>Users describe what went wrong and can attach a screenshot.</dd></div>
<div><dt>Track the fix in Linear</dt><dd>rBug creates an issue in the team you choose during setup.</dd></div>
<div><dt>Follow up in Slack</dt><dd>Discuss the report in its own thread and use a Linear webhook to send status changes back to it.</dd></div>
</dl></div></section>
<section class="story setup" id="setup"><div class="wrap"><h2>Connect your app.</h2>
<ol class="steps"><li class="card"><h3>Install the package</h3><p>Download the npm package and run <code>npm install /path/to/rbug.tgz</code> in your app project.</p></li>
<li class="card"><h3>Pick your destinations</h3><p>Run <code>npx rbug setup --slack-oauth</code> to connect a Slack channel and a Linear team. Add <code>--next</code> for Next.js App Router.</p></li>
<li class="card"><h3>Add the Report bug button</h3><p>Connect rBug to your app’s sign-in and mount the reporting UI. <a href="${rbugSource}#run-onboarding">Read the setup guide</a>.</p></li></ol></div></section>
<section class="closing"><div class="wrap"><h2>Ready for your first <em>bug report.</em></h2>${bugActions()}</div></section>`,
        { name: "rBug", icon: rbugIcon, repository: rbugSource, canonical: rbugPageURL });
}

function catalog(ready) {
    return document("rBrain Apps | Mac apps and source code", "Mac apps and source code from rBrain.",
        `<div class="wrap"><section class="catalog-intro"><h1>rBrain <em>Apps.</em></h1>
<p class="lede">Download our apps and explore their source code.</p></section>
<section class="catalog-grid" aria-label="rBrain apps"><article class="card">
<div class="card-heading"><img src="${rbrainIcon}" alt=""><h2><a href="https://rbrain.ai/">rBrain</a></h2></div>
<p>Your AI chief of staff for your calendar, inbox, bills, and agents.</p>
<div class="actions"><a class="button primary" href="https://rbrain.ai/download/mac">Download for Mac ↓</a></div>
<p class="release-meta">Apple Silicon</p>
</article><article class="card">
<div class="card-heading"><img src="${captureIcon}" alt=""><h2><a href="${mainProductURL}">rCapture</a></h2></div>
<p>Screenshots, on-device text capture, and markup for Mac.</p>${releaseActions(ready)}</article>
<article class="card">
<div class="card-heading"><img src="${productOrigin}/rbug-icon.png" alt=""><h2><a href="${rbugPageURL}">rBug</a></h2></div>
<p>A bug report button for web apps. Capture a screenshot, file an issue in Linear, and follow the report in Slack.</p>
<div class="actions"><a class="button primary" href="${rbugDownload}">Download npm package</a><a class="button secondary" href="${rbugSource}#install">Install guide</a><a class="button secondary" href="${slackInstall}">Add to Slack</a></div>
</article></section></div>`, { catalog: true });
}

export default {
    async fetch(request, env) {
        const { hostname, pathname } = new URL(request.url);
        if (!["GET", "HEAD"].includes(request.method)) return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
        const head = request.method === "HEAD";
        const productHost = hostname === "rcapture.rbrain.ai" || hostname === "framecapture.rbrain.ai" || hostname.endsWith(".workers.dev");
        const isAppcast = pathname === "/updates/appcast.xml";
        const isUpdate = /^\/updates\/(?:FrameCapture|rCapture)-\d+\.\d+\.\d+-\d+\.dmg$/.test(pathname);
        if (productHost && (isAppcast || isUpdate)) {
            const key = pathname.slice(1);
            const object = await (head ? env.DOWNLOADS.head(key) : env.DOWNLOADS.get(key));
            if (!object) return new Response(null, { status: 404 });
            return new Response(head ? null : object.body, {
                headers: {
                    "content-type": isAppcast ? "application/rss+xml; charset=utf-8" : "application/x-apple-diskimage",
                    "content-length": String(object.size),
                    "cache-control": isAppcast ? "no-cache" : "public, max-age=31536000, immutable",
                    "x-content-type-options": "nosniff"
                }
            });
        }
        const asset = productHost && Object.hasOwn(demoImages, pathname) ? demoImages[pathname] : null;
        const isInstaller = pathname === `/${installer}` || pathname === "/download";
        const icon = productHost && Object.hasOwn(productIcons, pathname) ? productIcons[pathname] : null;
        if (productHost && (asset || isInstaller || icon)) {
            const key = asset ?? icon ?? installer;
            const object = await (head ? env.DOWNLOADS.head(key) : env.DOWNLOADS.get(key));
            if (!object) return new Response(head ? null : "File is not available.", { status: 404 });
            const headers = {
                "content-type": asset ? "image/webp" : icon ? "image/png" : "application/x-apple-diskimage",
                "content-length": String(object.size),
                "cache-control": isInstaller ? "public, max-age=300" : "public, max-age=3600",
                "x-content-type-options": "nosniff"
            };
            if (isInstaller) headers["content-disposition"] = `attachment; filename="${installer}"`;
            return new Response(head ? null : object.body, { headers });
        }
        const isCatalog = ["/catalog", "/catalog/"].includes(pathname) && (hostname === "apps.rbrain.ai" || productHost);
        const isMainProduct = hostname === "rbrain.ai" && ["/rcapture", "/rcapture/", "/framecapture", "/framecapture/"].includes(pathname);
        const isBugProduct = hostname === "rbrain.ai" && ["/rbug", "/rbug/"].includes(pathname);
        if (!isCatalog && !isMainProduct && !isBugProduct && (!productHost || pathname !== "/")) return new Response("Not found", { status: 404 });
        const ready = !isBugProduct && Boolean(await env.DOWNLOADS.head(installer));
        return new Response(head ? null : isCatalog ? catalog(ready) : isBugProduct ? bugProduct() : product(ready), {
            headers: {
                "content-type": "text/html; charset=utf-8",
                "cache-control": "public, max-age=60",
                "content-security-policy": "default-src 'none'; img-src 'self' https://rcapture.rbrain.ai https://framecapture.rbrain.ai https://rbrain.ai; style-src 'unsafe-inline' https://api.fontshare.com https://fonts.googleapis.com; font-src https://cdn.fontshare.com https://fonts.gstatic.com; frame-ancestors 'none'",
                "x-content-type-options": "nosniff"
            }
        });
    }
};
