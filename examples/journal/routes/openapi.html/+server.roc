import openapi.OpenApi

## GET /openapi.html: the OpenAPI document in Scalar, which reads openapi.json beside it.
respond! = |{ request, .. }| OpenApi.page_route(request, Scalar)
