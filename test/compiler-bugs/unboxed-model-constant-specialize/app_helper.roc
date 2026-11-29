app [main] { pf: platform "platform/main.roc" }

empty = []

helper = |{}| { seen: empty }

main = {
    init: helper,
    read: |model| model.seen.len(),
}
