#!/usr/bin/env python3
# A made-up Roc Solid app of N pages, to see how the compiler's time and memory, and the browser's
# download, grow with an app (PROPOSAL.md, beside this folder; measure.sh runs it).
#
#   gen-app.py <N> <dir> [--own 6] [--rows 16]
#
# What it writes (an app `rocx generate` and `rocx build` take as any other; <dir> is in this
# repository, since its main.roc names the platform by a path from it):
#   routes/+layout.rocx              the document, a bar of links (Nav) and the page
#   routes/+page.rocx, routes/p<i>/  N pages. Each has a heading and paragraphs of its own, `--own`
#                                    components of its own (Own<i>Alpha, Own<i>Beta, …), the two
#                                    components of its group (five pages a group: G<g>Table,
#                                    G<g>Filter), and the three every page uses (Card, Counter, Meter).
#   components/                      those components. Each has signals, a memo, handlers, a list
#                                    of `--rows` rows with words of its own rendered by `.map`, and
#                                    a part shown or hidden; their shapes differ by a seed, so no
#                                    two compile to the same code.
# With the defaults a page adds about 33 KB to the browser's wasm (4 KB with brotli): a light page,
# about a page of this repository's docs site, and a fifth of its examples' median page.
import os, random, shutil, sys

n = int(sys.argv[1])
out = sys.argv[2]
arg = lambda name, default: int(sys.argv[sys.argv.index(name) + 1]) if name in sys.argv else default
OWN, ROWS = arg("--own", 6), arg("--rows", 16)
WORDS = "amber anchor apple arrow atlas autumn badge baker basil beacon birch bison blossom bolt border breeze bridge bronze brook cable cactus candle canyon cedar chalk cinder cliff clover cobalt comet copper coral cotton crane crater cricket crystal dagger daisy delta desert dune eagle ember fable falcon feather fern fjord flint forest fossil garnet ginger glacier granite harbor hazel heron hollow indigo iris island ivory jasper juniper kernel lagoon lantern larch laurel linen lotus magnet maple marble meadow mesa mint mirror moss nectar nickel north oasis ocean olive onyx opal orchid otter pebble pepper pine planet plume prairie quartz quill rapid raven reef river saffron sage salmon sand shadow silver slate spruce summit thistle thunder timber topaz tundra valley velvet violet walnut willow winter zephyr".split()

def words(rng, count):
    return " ".join(rng.choice(WORDS) for _ in range(count))

def sentence(rng, count=None):
    text = words(rng, count or rng.randint(8, 16))
    return text[0].upper() + text[1:] + "."

def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").write(text)

def component(name, seed, rows=ROWS):
    """A component with state: a counter, a toggle, a filter, a memo, and a list of rows of its own."""
    rng = random.Random(seed)
    # Names no other component has (made-up words, which compress as an app's own text does, not as
    # one vocabulary repeated).
    made = lambda: "".join(rng.choice("bcdfghjklmnprstvwz") + rng.choice("aeiou") for _ in range(rng.randint(2, 4)))
    items = [(f"{made()} {made()}", rng.randint(1, 90), made()) for k in range(rows)]
    a, b, c = rng.randint(2, 9), rng.randint(1, 20), rng.randint(2, 6)
    tag = rng.choice(["section", "article", "aside", "div"])
    shapes = [
        # the row's parts, in a few arrangements
        '<li key={item.name} class={if (item.qty > limit!()) "over" else "under"}><b>{item.name}</b> <span>{item.kind}</span> <em>{(item.qty * factor!()).to_str()}</em></li>',
        '<li key={item.name}><span class="kind">{item.kind}</span> {item.name}: {(item.qty + factor!()).to_str()} {if (item.qty > limit!()) "high" else "low"}</li>',
        '<li key={item.name}><button type="button" on:click={|| set_limit!(item.qty)}>{item.name}</button> <small>{item.kind} {(item.qty * factor!() + %d).to_str()}</small></li>' % b,
    ]
    row = shapes[rng.randrange(len(shapes))]
    extra = rng.choice([
        '<p class="note">{if (total!() > %d) "%s" else "%s"}</p>' % (b * 40, sentence(rng, 6), sentence(rng, 6)),
        '<p class="note">%s {(total!() - %d).to_str()}</p>' % (sentence(rng, 5), b),
        '<label>%s <input type="number" value={limit!().to_str()} on:input.value={|text| set_limit!(Name.number(text, %d))} /></label>' % (words(rng, 2), b),
    ]).replace("Name.", f"{name}.")
    listed = ",\n\t\t\t".join('{ name: "%s", qty: %d.I64, kind: "%s" }' % item for item in items)
    return f'''import pf.Html
import pf.Solid exposing [create_signal!, create_memo!]

## {sentence(rng)} (Made by test/compiler-bugs/proposal/gen-app.py.)
{name} := [].{{
	view! : {{ title : Str, start : I64 }} => Html
	view! = |{{ title, start }}| {{
		(factor!, set_factor!) = create_signal!(start)
		(limit!, set_limit!) = create_signal!({b}.I64)
		(open!, set_open!) = create_signal!(Bool.{rng.choice(["True", "False"])})
		items = [
			{listed},
		]
		total! = create_memo!(
			|| {{
				by = factor!()
				items.fold(0.I64, |sum, item| sum + item.qty * by + {a})
			}},
		)
		over! = create_memo!(
			|| {{
				most = limit!()
				items.keep_if(|item| item.qty > most).len()
			}},
		)
		<{tag} class="{name.lower()}">
			<h2>{{title}}</h2>
			<p>{sentence(rng)} {sentence(rng)}</p>
			<p>
				<button type="button" on:click={{|| set_factor!(factor!() + {c})}}>{words(rng, 2)} {{factor!().to_str()}}</button>
				<button type="button" on:click={{|| set_factor!({name}.clamp(factor!() - {c}))}}>{words(rng, 1)}</button>
				<button type="button" on:click={{|| set_limit!({b}.I64)}}>{words(rng, 1)}</button>
				<button type="button" on:click={{|| set_open!(!open!())}}>{{if (open!()) "{words(rng, 2)}" else "{words(rng, 2)}"}}</button>
			</p>
			{{if open!() {{
				<ul>
					{{...items.map(|item| {row})}}
				</ul>
			}}}}
			<p class="total">{words(rng, 2)} {{total!().to_str()}}, {words(rng, 1)} {{over!().to_str()}}</p>
			{extra}
		</{tag}>
	}}

	clamp : I64 -> I64
	clamp = |value| if (value < {a}) {a} else value

	number : Str, I64 -> I64
	number = |text, fallback| I64.from_str(text) ?? fallback
}}
'''

def page(index, own, group):
    rng = random.Random(1000 + index)
    up = "../" if index == 0 else "../../"
    used = own + [f"G{group}Table", f"G{group}Filter", "Card", "Counter", "Meter"]
    imports = "\n".join(f"import {up}components/{name}" for name in used)
    parts = "\n\t\t".join(f'<{name} title="{words(rng, 3)}" start={{{rng.randint(1, 9)}.I64}} />' for name in used)
    paragraphs = "\n\t\t".join(f"<p>{sentence(rng)} {sentence(rng)} {sentence(rng)}</p>" for _ in range(4))
    return f'''import pf.Html
import pf.Solid exposing [create_signal!]
{imports}

## Page {index} of a made-up app (test/compiler-bugs/proposal/gen-app.py).
view! = |_| {{
	(visits!, set_visits!) = create_signal!({index}.I64)
	<main>
		<h1>Page {index}: {words(rng, 3)}</h1>
		{paragraphs}
		<p><button type="button" on:click={{|| set_visits!(visits!() + 1)}}>{words(rng, 2)} {{visits!().to_str()}}</button></p>
		{parts}
	</main>
}}
'''

shutil.rmtree(out, ignore_errors=True)
depth = os.path.relpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."), os.path.abspath(out))
write(f"{out}/main.roc", f'''## A made-up app of {n} pages (test/compiler-bugs/proposal/gen-app.py).
app [program] {{ pf: platform "{depth}/server/platform/main.roc" }}

import Generated/App

program = App.program({{
	init!: |_started| Ok({{}}),
}})
''')
write(f"{out}/.gitignore", "Generated/\nbuild/\n")
path = lambda i: "/" if i == 0 else f"/p{i}"
links = "\n\t\t\t\t\t".join(f'<a href="{path(i)}">Page {i}</a>' for i in range(min(n, 12)))
write(f"{out}/routes/+layout.rocx", f'''import pf.Html

## The document around every page of a made-up app: a bar of links, then the page.
view! = |{{ children, .. }}| {{
	<>
		<!doctype html>
		<html lang="en">
			<head>
				<meta charset="utf-8" />
				<meta name="viewport" content="width=device-width, initial-scale=1" />
				<title>A made-up app of {n} pages</title>
			</head>
			<body>
				<nav>
					{links}
				</nav>
				{{...children}}
			</body>
		</html>
	</>
}}
''')
for name, seed in [("Card", 1), ("Counter", 2), ("Meter", 3)]:
    write(f"{out}/components/{name}.rocx", component(name, seed))
for group in range((n + 4) // 5):
    for kind in ["Table", "Filter"]:
        write(f"{out}/components/G{group}{kind}.rocx", component(f"G{group}{kind}", 100 + group * 2 + (kind == "Filter")))
for index in range(n):
    own = [f"Own{index}{['Alpha', 'Beta', 'Gamma', 'Delta', 'Epsilon', 'Zeta', 'Eta', 'Theta', 'Iota', 'Kappa', 'Lambda', 'Mu'][k]}" for k in range(OWN)]
    for k, name in enumerate(own):
        write(f"{out}/components/{name}.rocx", component(name, 10000 + index * 10 + k))
    write(f"{out}/routes/+page.rocx" if index == 0 else f"{out}/routes/p{index}/+page.rocx", page(index, own, index // 5))
print(f"{out}: {n} pages, {3 + 2 * ((n + 4) // 5) + n * OWN} components")
