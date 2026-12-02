# intl

Internationalisation for Roc Solid apps: numbers, money, dates and relative times as each locale
writes them, plural rules, translated messages with plurals and selects, and the reader's locale,
chosen from a cookie or `Accept-Language`. It is plain Roc on no platform, so a page the server
renders and a component in the browser write the same text, and hydration finds what the server
wrote.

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
| `Locale` | A BCP 47 tag: `parse` (`Locale.parse("EN_us")` is `en-US`), `of` (a literal; crashes on a bad one), `tag`, `language_of`, `region_of`, `direction`; `fallbacks` (`pl-PL`, then `pl`); `accept_language(header)`; `best(wanted, supported, default)` and `lookup(wanted, supported)`; `wanted(request, cookie)`, what a request asks for |
| `Locales` | Each starter locale's data, from CLDR 48: `en`, `en_gb`, `de`, `fr`, `es`, `pl`, `cs`, `ru`, `ar`, `ja`, and `all`. A `Locales.Data` holds a locale's tag, its name in its own language, its number symbols, date names and patterns, relative-time words, and its plural rules (`cardinal`, `ordinal`). |
| `Plural` | CLDR's categories (`Category : [Zero, One, Two, Few, Many, Other]`), each language's cardinal and ordinal rules, `operands` (a number's digits, as plural rules read them), `of_dec` and `shortest`, `Forms` (a word for each category, `none` to spread) and `pick`, `name`, `from_name` |
| `NumberFormat` | Numbers by a locale's `Symbols`: `format` with `Options` (`{ min_fraction, max_fraction, grouping }`, `defaults` up to three fraction digits, grouped), `percent`, `compact`, `currency`, `currency_digits`, `digits` |
| `DateFormat` | Dates and times by CLDR's patterns (`d MMMM y`), in four styles (`Style : [Short, Medium, Long, Full]`): a locale's `Names` and a moment's `Fields` (`fields(ms, offset_minutes)`, or `of_date(date)`) to `date`, `time`, `date_time`, `month_year`, or any `pattern` |
| `RelativeTime` | "in 3 days", "3 dni temu" (`Unit : [Second, Minute, Hour, Day, Week, Month, Year]`): `format`, `days` (yesterday, today, tomorrow), and `between(ms)`, the unit a difference is said in |
| `Message` | The ICU MessageFormat subset: `parse`, `format`, `names`, `literal`, and `Arg : [Text(Str), Int(I64), Num(Dec), Moment(I64)]` |
| `Catalog` | Translated messages, a set for each locale, with fallback to the default: `new`, `empty`, `add`, `merge`, `find`, `has_key`, `keys`, `locales`, `default_locale`, `missing`, `problems`, `explain` |
| `Validation` | `catalog`: the words for packages/forms' issues (`too_short`, `not_email`, …) in every starter locale |
| `components/Language.rocx` | The reader's `Intl` as a Solid context, and `<Language>`, a picker that switches the page in place |

## On a phone

Everything but the picker is plain Roc, so on Android and iOS a number, a date and a message are
the same text as in the browser and from the server. `<Language>` is a `<select>`, which a phone
shows as its own list of choices. An app with no server asks the device for its languages with
`Browser.languages!`, which rocx-native answers on both phones with the system's languages (D-164);
a pick kept on the device goes through packages/device, whose `local.get` and `local.set` both
phones answer. Nothing in this package reaches past Roc itself.

`PROPOSALS.md` says what it waits on.
