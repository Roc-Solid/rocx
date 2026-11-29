app [main] { pf: platform "platform/main.roc" }

empty = []

main = {
    init: |{}| { seen: empty },
    read: |model| model.seen.len(),
}
