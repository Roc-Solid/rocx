# forms

Write a form's rules once, in Roc, and run them on both sides (zod's idea, for Roc). The browser
checks what is typed as it is typed. The endpoint the form posts to reads the posted body with the
same rules, into a typed record, or refuses it with the same issues, field by field. The rules go
past what a type can say: lengths, patterns, email addresses, ranges and steps, choices, days,
lists, and checks across fields. What comes out is a Roc record, and a record goes back in as the
fields a form would post for it (`write`), so a page's typed action to the endpoint is checked by
the same path.

The docs site's [Forms page](https://roc-solid.github.io/ecosystem/forms) is the reference: a live
demo, one schema read at the endpoint and checked in the page, every check, issue and function, the
regex engine, the components, and what isn't done yet.

## Installing it

Name the package in the app's header (`main.roc`). rocx gives the browser's half of the app the
same packages, so the header is the only place you name it. It is not a plugin: there is nothing to
add to `App.program`.

```roc
app [program] { forms: "../packages/forms/main.roc", pf: platform "../server/platform/main.roc" }
```

Then import what you need: `import forms.Form` (and `Value`, `Issues`, `Regex`) in any module, and
`import forms.LiveForm`, `forms.TextField`, `forms.CheckboxField` or `forms.IssueSummary` in a
`.rocx` file.

## API

| Module | What it does |
|---|---|
| `Form` | a form: fields by name (`Form.text`, `int`, `dec`, `checkbox`, `choice`, `date`, `field`, `optional`, `list`, `always`), put together with Roc's record builder; `.check`, `.check_at` (across fields), `.map`, `.try_map`, `.message`; `.parse(posted)`, `.parse_body(body)`, `.issues(posted)`; `.write(record)` (its fields again, D-249; `Form.Unwritten` says why not); `.attributes(name)` and `.json_schema()`; `.names()`, `.is_list(name)`, `.secrets()`; `Form.decode(body)` |
| `Value` | one value, read and checked: `Value.text(checks)`, `int`, `dec`, `checkbox`, `choice`, `date`; `.check`, `.map`, `.try_map`, `.parse(raw)`; `.write(value)` (its text again; `Value.Unwritten`); `.attributes()`, `.schema()`, `.is_required()` |
| `Issues` | what is wrong: `Issues.Issue` (`field`, `code`, `message`), `Issues.Code`; `at_field`; `status` (422); `english`, `key` and `params` (for translations); `at`, `under`, `messages`; `to_json`, `from_json`, `refusal`, `from_problem` |
| `Regex` | regular expressions in plain Roc, in linear time: `compile`, `must`, `source`, `matches`, `found_in`, `find`, `find_all` |
| `LiveForm`, `<TextField>`, `<CheckboxField>`, `<IssueSummary>` | the components (`components/`, copied into the app): a form's state in a component (`LiveForm.of!`, `filled!`, `local!`, `local_filled!`), and the fields and the summary that show it. A failure that is no field's (a 404, a 500, no answer) is `live.problem!()`, for the page to say. `live.saying(…)` says its issues in another language |

## On a phone

The rules are plain Roc, so a phone checks a form with the same code as the browser and the
endpoint. The components are markup and signals, which rocx-engine runs on Android and iOS as it
does in the browser: the fields are the phone's own inputs, and the engine sends the form and reads
the endpoint's issues back (`Router.use_action!`). Nothing here reaches past Roc, so there is no
native half to write. On Android, `novalidate` works as in a browser: without it, the phone holds a
send back on what the inputs' attributes say, with its own message at the field (native/README.md,
"Forms").

`PROPOSALS.md` says what it waits on.
