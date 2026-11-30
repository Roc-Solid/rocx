import openapi.OpenApi
import ../../Generated/Api

## GET /openapi.json: the endpoints' OpenAPI document, which rocx writes (`Api.openapi`).
respond! = |{ request, .. }| OpenApi.document_route(request, Api.openapi)
