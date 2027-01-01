## Charts: the arithmetic a chart is drawn with. Scales put a value at a place (`Scale`, `Band`),
## ticks fall on round numbers (`Ticks`), SVG paths go through points (`Path`), numbers become
## labels (`Format`), a value glides to a new one a frame at a time (`Ease`), some points glide to more
## of them or fewer (`Glide`), a mark keeps its key and its colour while the data changes (`Keys`), a
## mark is pointed at, held and kept (`Pick`), marks dragged over are added up or compared (`Stretch`), and sessions become candles, weeks and months, and the paths and ticks a candlestick chart is drawn with (`Candles`). It is plain Roc, on no
## platform, so a page rendered once and a component in the browser use the same code. Its numbers
## are `Dec`s, so a tick is 0.3 and not 0.30000000000000004.
##
## The components (`<BarChart>`, `<StackedBarChart>`, `<LineChart>`, `<StackedAreaChart>`,
## `<MultiLineChart>`, `<Sparkline>`, `<DonutChart>`, `<ScatterChart>`, `<Heatmap>`,
## `<CandleChart>`) are in `components/`: `rocx generate` copies them into each app that names this
## package, since a package can't import a platform's `Html` for both apps at once. See README.md.
package [Band, Candles, Ease, Format, Glide, Keys, Path, Pick, Scale, Stretch, Ticks] {}
