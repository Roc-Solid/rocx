# charts

Bar, stacked bar, line, stacked area, sparkline, donut, scatter and heatmap charts for Roc Solid
apps, drawn as SVG. The server renders them into the page and the browser hydrates them like any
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
| `<Sparkline>` | `data! : () => List(Dec)`, `label! : () => Str` |
| `<DonutChart>` | `data! : () => List(DonutChart.Slice)`, `label`, `format`, `total`, `thickness`, `legend` |
| `<ScatterChart>` | `data! : () => List(ScatterChart.Dot)`, `label`, `format_x`, `format_y` |
| `<Heatmap>` | `data! : () => List(List(Dec))`, `rows`, `columns`, `label`, `format` |

The arithmetic they draw with, for charts of your own, is `Scale`, `Band`, `Ticks`, `Path`,
`Format`, `Ease` and `Keys`.
