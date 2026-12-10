# server! is an app's own where the module names it (D-023): defined, with its type.
server! : Str => Try(Str, [])
server! = |name| Ok(name)

x = server!("acme")

# rocx: generated from own-annotated.rocx: edit that file, not this one. Line N here is line N there.
