platform ""
    requires {
        [Model : model] for main : { init : {} -> model, read : model -> U64 }
    }
    exposes []
    packages {}
    provides { "entry": entry }
    targets: {
        x64glibc: { inputs: [app], output: Archive },
        arm64glibc: { inputs: [app], output: Archive },
        x64musl: { inputs: [app], output: Archive },
        arm64musl: { inputs: [app], output: Archive },
        x64mac: { inputs: [app], output: Archive },
        arm64mac: { inputs: [app], output: Archive },
        x64win: { inputs: [app], output: Archive },
        arm64win: { inputs: [app], output: Archive },
        x64mingw: { inputs: [app], output: Archive },
        arm64mingw: { inputs: [app], output: Archive },
    }

entry : {} -> U64
entry = |{}| (main.read)((main.init)({}))
