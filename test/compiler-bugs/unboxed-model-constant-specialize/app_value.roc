app [main] { pf: platform "platform/main.roc" }

empty = []

main = {
    init: |{}| { value: 0.U64, seen: empty },
    read: |model| model.value + model.seen.len(),
}
