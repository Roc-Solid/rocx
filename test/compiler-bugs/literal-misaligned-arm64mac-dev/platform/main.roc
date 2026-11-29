## One target: the app alone, as an archive for arm64mac, which repro.sh links with host.c by the
## system's `cc` (Apple's linker), as native/mac links web/platform's apps with rocx's Mac host.
platform ""
	requires {} { main! : () => U64 }
	exposes []
	packages {}
	provides { "roc_main": main_for_host! }
	targets: {
		arm64mac: { inputs: [app], output: Archive },
	}

main_for_host! : () => U64
main_for_host! = main!
