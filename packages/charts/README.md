# charts

Bar, stacked bar, line, stacked area, multi-line, sparkline, donut, scatter, heatmap and candlestick charts
for Roc Solid apps, drawn as SVG. The server renders them into the page and the browser hydrates them like any
other component. When the data changes, a chart glides to it, a frame at a time; once it gets
there, nothing runs. A week that becomes a month opens around the days both have (`<LineChart>`,
`<StackedAreaChart>`), and a band or a series that comes or goes rises or closes up between the others
(`<StackedAreaChart>`, `<StackedBarChart>`).

The docs site's [Charts page](https://roc-solid.github.io/ecosystem/charts) is the reference: each
chart live, with buttons that give it other data and restyle it three ways, every prop, how they
move, the custom properties they are styled by, every function of the arithmetic, and the limits.

## Installing it

Name the package in the app's header (`main.roc`), by its directory's name:

```roc
app [program] { charts: "../packages/charts/main.roc", pf: platform "…/server/platform/main.roc" }
```

It is not a plugin: there is nothing to add to `App.program`. `rocx generate` (which `rocx dev` and
`rocx build` run first) copies each component into the app's `Generated/charts/`
(`Generated/charts/BarChart.roc`), and in a `.rocx` file `import charts.BarChart` imports that copy.
The arithmetic (`main.roc`) is plain Roc on no platform, so both halves of the app, and tests,
import it as it is (`import charts.Format`).

## API

| Component | Props |
|---|---|
| `<BarChart>` | `data! : () => List(BarChart.Bar)`, `label`, `format`, `padding` |
| `<StackedBarChart>` | `data! : () => List(StackedBarChart.Column)`, `series`, `label`, `format`, `padding`, `colors`, `legend`, `rise` |
| `<LineChart>` | `data! : () => List(LineChart.Point)`, `label`, `format`, `format_x`, `smooth` |
| `<StackedAreaChart>` | `data! : () => StackedAreaChart.Data`, `label`, `format`, `format_x`, `smooth`, `resting`, `legend`, `rise` |
| `<MultiLineChart>` | `data! : () => MultiLineChart.Data`, `label`, `format`, `format_x`, `smooth`, `legend` |
| `<Sparkline>` | `data! : () => List(Dec)`, `label! : () => Str` |
| `<DonutChart>` | `data! : () => List(DonutChart.Slice)`, `label`, `format`, `total`, `thickness`, `legend` |
| `<ScatterChart>` | `data! : () => List(ScatterChart.Dot)`, `label`, `format_x`, `format_y` |
| `<Heatmap>` | `data! : () => List(List(Dec))`, `rows`, `columns`, `label`, `format` |
| `<CandleChart>` | `data! : () => List(Candles.Candle)`, `marks!`, `picked!`, `pick!`, `rules!`, `label`, `format`, `format_amount`, `format_change`, `note`, `look`, `words`, `range`, children |

The arithmetic they draw with, for charts of your own, is `Scale`, `Band`, `Ticks`, `Path`,
`Format`, `Ease`, `Glide` (from some points to more of them, or fewer), `Keys`, `Pick` (which mark someone looks at) and `Candles` (sessions as weeks and months, a range moved and zoomed,
marks on their days, rules where quarters
begin, the candles' paths).

`rise` is for a chart that comes onto a page already there (another measure picked, a tab opened): it opens
with nothing drawn and rises to its data. Leave it off for a chart the page opens with: a page's first
render has no frames, so the chart would be empty until the browser runs.

`<CandleChart>` doesn't glide when its data changes, as the others do: it draws thousands of
sessions as four paths, and a new one just appears. Its controls' words are English unless
`words` gives others.

## Pointing, tapping, dragging

- **A mouse** shows the point, bar or cell it is over. A click keeps it: it shows again once the mouse
  is off the chart, until another is clicked, or the same one again.
- **A finger** put down shows the one under it, and takes the choice along as it moves across. Lifted,
  it leaves it chosen, so its numbers can be read. A second tap on it lets go. Moved up or down, the
  finger scrolls the page, and what was chosen stays.
- **Dragged along a `<LineChart>`**, by mouse or finger, from one point to another: the stretch between them is
  shaded, over it stand both values and the change in percent (`91 → 109 (+20%)`), and under it both `x`s
  (`26 Dec – 1 Jan`). Let go, it stays until something else is clicked or tapped. From zero or less there is no percent to
  say, and the values stand alone.
- **`<CandleChart>`** moves along its days when dragged. A finger held still for a third of a second
  first reads the days under it instead. A tap or a click keeps a day.

What is kept is the day itself (a point's `x`, a bar's label), not its place, so it stays that one
when data is added around it, and is let go of when its day is gone. `<DonutChart>` and `<ScatterChart>` have no days to go along: a tapped
slice or dot has the focus, and shows until another does. `Pick` is this, for charts of your own, and `Pick.span` the
stretch dragged over.

## On a phone

In a phone's browser, the charts are as above. In an app built for a phone (rocx's experimental native
hosts):

The charts are pure Roc and SVG, with no script of their own, so on Android and iOS they run in the
same engine as in the browser and glide the same way. The phone draws each `<svg>` as one view
(`native/core/src/svg.rs`): paths, shapes and text, with the fill, stroke and dashes from the
attributes and the stylesheet. What it can't draw yet (gradients, clipping, a CSS `filter` such as
Neon's glow) is left out. Each frame of a glide sends the whole drawing again, so a glide costs a
few milliseconds a frame (`native/README.md`).

`<CandleChart>` draws the same way: its candles are four paths, its range is a menu, and its
interval's button and marks are buttons. Its width is measured (`on:viewport`), as in a browser.

A finger points at a chart on Android as in a browser (above): a tap shows a point, bar or cell and
keeps it, a finger moved across goes along them, and one moved up or down scrolls the page
(`native/README.md`, Touches). Not yet: on iOS, where a chart shows what it shows with nothing pointed
at; `<DonutChart>`'s slices and `<ScatterChart>`'s dots, on either phone.

`<CandleChart>` zooms by the wheel (`on:wheel.turn`) and the arrow keys, which a phone has neither of: there the menu's ranges are the zoom, for now.
