# intl

Internationalisation for Roc Solid apps: numbers, money, dates and relative times as each locale
writes them, plural rules, translated messages with plurals and selects, and the reader's locale,
chosen from a cookie or `Accept-Language` (with no server, from a pick kept on the device or the
device's languages). It is plain Roc on no platform, so a page the server renders and a component
in the browser write the same text, and hydration finds what the server wrote.

The docs site's [Intl page](https://roc-solid.github.io/ecosystem/intl) is the reference: a live
demo, what each starter locale writes (computed as the site is built), the reader's locale and the
`<Language>` picker, every formatting function, messages and catalogs, forms' issues, the modules,
the locale data, and how it differs from JavaScript's `Intl`. `example/` is a small app that uses
the package on both platforms; the page's listings are its files.

## Installing it

Name the package in the app's header (`main.roc`), by its directory's name:

```roc
app [program] { intl: "../packages/intl/main.roc", pf: platform "…/server/platform/main.roc" }
```

Any file of either half of the app, or a test, imports the modules as they are
(`import intl.Intl`, `intl.Locales`, `intl.Catalog`). The one component,
`components/Language.rocx`, is copied into the app when rocx writes its code
(`Generated/intl/Language.roc`), as every package's components are, and `import intl.Language`
imports that copy. It is not a plugin: there is nothing to add to `App.program`.

## API

| Module | What it does |
|---|---|
| `Intl` | One locale's way of writing things, and its messages. Made with `new`, `choose` or `for_tag`; then `with_catalog`, `in_offset`, the formatting functions (`number`, `currency`, `date`, `relative`, `ago`, `plural`…), and `t`, `format`, `translated`, `issue`, `error`. |
| `Locale` | A BCP 47 tag: `parse` (`Locale.parse("EN_us")` is `en-US`), `of` (a literal; crashes on a bad one), `tag`, `language_of`, `region_of`, `direction`; `fallbacks` (`pl-PL`, then `pl`); `accept_language(header)`; `best(wanted, supported, default)` and `lookup(wanted, supported)`; `wanted(request, cookie)`, what a request asks for; `wanted_on_device(kept, languages)`, what a device asks for |
| `Locales` | Each starter locale's data, from CLDR 48: `en`, `en_gb`, `de`, `fr`, `es`, `pl`, `cs`, `ru`, `ar`, `ja`, and `all`. A `Locales.Data` holds a locale's tag, its name in its own language, its number symbols, date names and patterns, relative-time words, and its plural rules (`cardinal`, `ordinal`). |
| `Plural` | CLDR's categories (`Category : [Zero, One, Two, Few, Many, Other]`), each language's cardinal and ordinal rules, `operands` (a number's digits, as plural rules read them), `of_dec` and `shortest`, `Forms` (a word for each category, `none` to spread) and `pick`, `name`, `from_name` |
| `NumberFormat` | Numbers by a locale's `Symbols`: `format` with `Options` (`{ min_fraction, max_fraction, grouping }`, `defaults` up to three fraction digits, grouped), `percent`, `compact`, `currency`, `currency_digits`, `digits` |
| `DateFormat` | Dates and times by CLDR's patterns (`d MMMM y`), in four styles (`Style : [Short, Medium, Long, Full]`): a locale's `Names` and a moment's `Fields` (`fields(ms, offset_minutes)`, or `of_date(date)`) to `date`, `time`, `date_time`, `month_year`, or any `pattern` |
| `RelativeTime` | "in 3 days", "3 dni temu" (`Unit : [Second, Minute, Hour, Day, Week, Month, Year]`): `format`, `days` (yesterday, today, tomorrow), and `between(ms)`, the unit a difference is said in |
| `Message` | The ICU MessageFormat subset: `parse`, `format`, `names`, `literal`, and `Arg : [Text(Str), Int(I64), Num(Dec), Moment(I64)]` |
| `Catalog` | Translated messages, a set for each locale, with fallback to the default: `new`, `empty`, `add`, `merge`, `find`, `has_key`, `keys`, `locales`, `default_locale`, `missing`, `problems`, `explain` |
| `Validation` | `catalog`: the words for packages/forms' issues (`too_short`, `not_email`, …) in every starter locale |
| `components/Language.rocx` | The reader's `Intl` as a Solid context (`Store`: `intl!`, `choose!`, `supported`, `settled!`), made by `store!` (the language a server chose) or `device_store!` (an app with no server), and `<Language>`, a picker that switches the page in place |

## With no server

An app with no server (a static copy, a phone app built `--no-server`) makes its store with
`Language.device_store!({ supported, catalog, remembered!, remember! })`: in the default as the
page renders, then, once it is drawn, in the language kept on the device (a pick, `remembered!`),
else the closest of the device's own (`Browser.languages!`, D-164). Only a pick is kept
(`remember!`, as `store!`'s), so an app nobody picked a language in follows the device's, and
`settled!()` says when the switch is done. The
page's [With no server](https://roc-solid.github.io/ecosystem/intl#no-server) shows examples/rack's.

## On a phone

Everything but the picker is plain Roc, so on Android and iOS a number, a date and a message are
the same text as in the browser and from the server. `<Language>` is a `<select>`, which a phone
shows as its own list of choices. Nothing in this package reaches past Roc itself: `device_store!`
asks the device through `Browser.languages!` (rocx's own question) and the app's `remembered!`
and `remember!` (packages/device's `Storage`, usually), each answered on every target:

| Target | The device's languages (`Browser.languages!`) | Where a pick is kept (packages/device's `Storage`) | When it settles |
|---|---|---|---|
| A browser | `navigator.languages` | `localStorage` | once the page has hydrated: the HTML (the default's) shows first |
| Android | the system's (`LocaleList`) | the app's `SharedPreferences` | before the first page is drawn |
| iOS (the simulator) | the system's (`NSLocale.preferredLanguages`) | the app's `NSUserDefaults` | before the first page is drawn |
| The Mac runner (tests) | `ROCX_LANGUAGES` (`pl-PL,en`), none if unset | memory, for the run | before the first page is drawn |

A phone draws an app's pages itself and runs `on_settled!` as it mounts them, so the first page it
shows is already in the settled language.

`PROPOSALS.md` says what it waits on.
