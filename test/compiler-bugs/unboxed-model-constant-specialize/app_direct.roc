app [main] { pf: platform "platform/main.roc" }

empty = []

start = { seen: empty }

main = {
    init: |{}| start,
    read: |model| model.seen.len(),
}
