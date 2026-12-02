# qr

QR codes in plain Roc: text in, a code out, drawn as SVG. A page shows one with `<QrCode>`, the
server draws one into an email or a file with `Qr.svg`, and rocx prints one in the terminal. The
encoder runs on no platform, so the browser, the server, rocx and a test all run the same code.

The docs site's [QR codes page](https://roc-solid.github.io/ecosystem/qr) is the reference: a live
demo, the component's props, every function and type, how big codes get, and how the encoder is
made and tested.

## Installing it

Name the package in the app's header, then import what you use:

```roc
app [program] { pf: platform "../server/platform/main.roc", qr: "../packages/qr/main.roc" }
```

```roc
import qr.Qr       # the encoder and its drawings
import qr.QrCode   # the component, in a .rocx file
```

`rocx generate` (which `rocx dev` and `rocx build` run first) copies `components/QrCode.rocx` into
each app that names the package, as `Generated/qr/QrCode.roc`. It is not a plugin: there is nothing
to register.

## API

```rocx
<QrCode text={"https://example.com/join/${room!()}"} label="Join the room" class="join-code" />
```

| Prop | Type | Default | What it is |
|---|---|---|---|
| `text` | `Str` | (required) | What the code says: usually a URL. A getter, as every value prop of an effectful component is. |
| `level` | `Qr.Level` | `Medium` | How much of the code may be damaged and still read: `Low` (about 7%), `Medium` (15%), `Quartile` (25%) or `High` (30%). The higher, the bigger the code. |
| `label` | `Str` | `"QR code"` | What the code is, for screen readers (`aria-label`, with `role="img"`). |
| `class` | `Str` | `""` | More classes for the `<svg>`, besides `qr-code`. |

Anywhere else, `Qr.encode(text, level)` makes a code (or `Err(TooLong)`), and `Qr.svg`, `Qr.path`
with `Qr.view_box`, `Qr.terminal` and `Qr.pbm` draw it. `Qr.is_dark(code, x, y)` reads one module,
and `Qr.capacity(level)` is the most bytes a code holds
([Anywhere else](https://roc-solid.github.io/ecosystem/qr#anywhere)).

## On a phone

The encoder is plain Roc, so a phone makes the same code as the browser and the server. On Android
and iOS, `<QrCode>`'s `<svg>` (a `<rect>` and one `<path>`) is drawn by rocx-native as an `svg` view
(native/README.md), with no script and nothing for a phone's shell to answer.

`PROPOSALS.md` says what it waits on.
