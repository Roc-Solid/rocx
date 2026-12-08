# charts

Bar, stacked bar, line, stacked area, multi-line, sparkline, donut, scatter, heatmap and candlestick charts
for Roc Solid apps, drawn as SVG. The server renders them into the page and the browser hydrates them like any
other component. When the data changes, a chart glides to it, a frame at a time; once it gets
there, nothing runs.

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
| `<StackedBarChart>` | `data! : () => List(StackedBarChart.Column)`, `series`, `label`, `format`, `padding` |
| `<LineChart>` | `data! : () => List(LineChart.Point)`, `label`, `format`, `format_x`, `smooth` |
| `<StackedAreaChart>` | `data! : () => StackedAreaChart.Data`, `label`, `format`, `format_x`, `smooth`, `resting`, `legend` |
| `<MultiLineChart>` | `data! : () => MultiLineChart.Data`, `label`, `format`, `format_x`, `smooth`, `legend` |
| `<Sparkline>` | `data! : () => List(Dec)`, `label! : () => Str` |
| `<DonutChart>` | `data! : () => List(DonutChart.Slice)`, `label`, `format`, `total`, `thickness`, `legend` |
| `<ScatterChart>` | `data! : () => List(ScatterChart.Dot)`, `label`, `format_x`, `format_y` |
| `<Heatmap>` | `data! : () => List(List(Dec))`, `rows`, `columns`, `label`, `format` |
| `<CandleChart>` | `data! : () => List(Candles.Candle)`, `marks!`, `picked!`, `pick!`, `rules!`, `label`, `format`, `format_amount`, `format_change`, `note`, `look`, `words`, `range`, children |

The arithmetic they draw with, for charts of your own, is `Scale`, `Band`, `Ticks`, `Path`,
`Format`, `Ease`, `Keys` and `Candles` (sessions as weeks and months, a range moved and zoomed,
marks on their days, rules where quarters
begin, the candles' paths).

`<CandleChart>` doesn't glide when its data changes, as the others do: it draws thousands of
sessions as four paths, and a new one just appears. Its controls' words are English unless
`words` gives others.

## On a phone

The charts are pure Roc and SVG, with no script of their own, so on Android and iOS they run in the
same engine as in the browser and glide the same way. The phone draws each `<svg>` as one view
(`native/core/src/svg.rs`): paths, shapes and text, with the fill, stroke and dashes from the
attributes and the stylesheet. What it can't draw yet (gradients, clipping, a CSS `filter` such as
Neon's glow) is left out. Each frame of a glide sends the whole drawing again, so a glide costs a
few milliseconds a frame (`native/README.md`).

`<CandleChart>` draws the same way: its candles are four paths, its range is a menu, and its
interval's button and marks are buttons. Reading a bar by pointing at it and dragging along the days
follow the pointer over its plot (`on:pointermove.point`), and its width is measured
(`on:viewport`); on a phone these are untried. It zooms by the wheel (`on:wheel.turn`) and the
arrow keys, which a phone has neither of: there the menu's ranges are the zoom, for now.
