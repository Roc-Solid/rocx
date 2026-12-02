import push.Push

## A subscription a page posts (`POST /push/subscribe`, packages/push): a visitor's (`Nobody`).
respond! = |{ request, .. }| Push.subscribe_route!(request, Nobody)
