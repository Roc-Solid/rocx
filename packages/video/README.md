# video

Videos made of an app's own components, as Remotion makes them of React's. A **composition** is a
component that reads the frame it is at and renders what that moment looks like. `<Player>` plays
it live in a page, and `rocx render` films it a frame at a time into an MP4 or a WebM. The same code
is the landing page's animation and the file you post, and it follows your components: when a
component changes, so does its video, the next time it plays or is rendered. It isn't a plugin: it
adds nothing to the server.

The docs site's [Video page](https://roc-solid.github.io/ecosystem/video) is the reference: a live
demo, writing a scene, the player and its clock, sequences, `Timeline`, rendering a file and its
options, the stories' transport, and what isn't there yet.

## Installing it

Name the package in the app's header:

```roc
app [program] { pf: platform "…/server/platform/main.roc", video: "…/packages/video/main.roc" }
```

Then import what you use in a `.rocx` file:

```roc
import video.Player
import video.Sequence
import video.Timeline
```

`rocx generate` (which `rocx dev` and `rocx build` run first) copies `components/Player.rocx` and
`components/Sequence.rocx` into each app that names the package (`Generated/video/`). Rendering a
file (`rocx render`) needs Chromium's headless shell and ffmpeg on the machine that renders, which
it finds through these variables:

| Variable | What it is |
|---|---|
| `CHROME` | Chromium's headless shell; else the newest one Playwright keeps in its cache. |
| `FFMPEG` | ffmpeg; else the one on PATH, else Nix's (`nixpkgs#ffmpeg-headless`, fetched once). |

## API

A scene reads its clock with `Player.clock!()` (`frame!`, `fps`, `frames`), a composition puts
scenes on its timeline with `<Sequence>` (`from`, `frames`, `hold`), and a page plays it with
`<Player>`:

```rocx
<Player frames={120} label="Acme's launch">
	<div class="launch">
		<Sequence frames={80}><LaunchTitle /></Sequence>
		<Sequence from={40}><LaunchCount /></Sequence>
	</div>
</Player>
```

| Prop | Type | What it is |
|---|---|---|
| `frames` | `U64` | How long it is, in frames. |
| `fps` | `U64 ?? 30` | Frames a second (0 is taken as 30). |
| `width`, `height` | `U64 ?? 1280`, `U64 ?? 720` | The video's size, in CSS pixels: what a render films (with `Flow`), or the stage's size (with `Scale`). |
| `fit` | `[Flow, Scale] ?? Flow` | `Flow`: the composition is laid out as any markup, at the player's width. `Scale`: it is laid out at `width` by `height` and scaled to the player's width (`on:viewport` measures it), as a video is. |
| `autoplay` | `Bool ?? Bool.True` | Plays from the start on its first animation frame. |
| `loop` | `Bool ?? Bool.True` | Plays again from the start when it ends; without, it stops on its last frame. |
| `poster` | `[Start, End, Frame(U64)] ?? End` | The frame the server renders, and the browser as it hydrates, and what shows where nothing plays it. |
| `controls` | `[Corner, Bar, Hidden] ?? Corner` | A play and pause button in its corner; a bar with the button, a scrubber and the time; or nothing to see. Anything that moves by itself for more than five seconds needs a way to pause it (WCAG 2.2.2): keep `Corner` on a page. |
| `label` | `Str ?? ""` | The player's `aria-label` (`role="group"`, `aria-roledescription="video"`). |
| `class` | `Str ?? ""` | Classes added to `video`. |
| children | markup | The composition. |

`Timeline` works out where a frame is along a span, eased, sprung or through keyframes
([Timeline](https://roc-solid.github.io/ecosystem/video#timeline)).

## On a phone

Nothing here reaches past Roc in a page: `<Player>` and `<Sequence>` are Roc on the platform's own
`on_frame!` and `on:viewport`, so there is no call or script for a phone to answer. The bar under
the video is an `<input type="range">`, which a phone shows as a text field so far: it holds the
frame's number, and typing one goes there. `clock.js` is `rocx render`'s: it runs in the renderer's
Chromium, never in an app's page.
