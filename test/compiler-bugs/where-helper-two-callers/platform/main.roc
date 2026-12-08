platform ""
    requires {
        main : {} -> U64
    }
    exposes []
    packages {}
    provides { "main": main_for_host }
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

main_for_host : {} -> U64
main_for_host = |{}| main({})
