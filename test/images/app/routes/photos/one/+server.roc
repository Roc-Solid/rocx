import pf.Server
import ../../../Photos

## GET /photos/one: a PNG (with an alpha channel), as an app answers a photo it keeps.
respond! = |_| Server.response({ type: "image/png", body: Bytes(Photos.one) })
