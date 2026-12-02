app [main] { pf: platform "platform/main.roc" }

import Clock
import Other

# Nothing calls Clock: importing it is enough, once the app calls another module.
main : {} -> U64
main = |{}| Other.twice(1)
