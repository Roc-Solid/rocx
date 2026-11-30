# Proposals: what packages/openapi could do next

None of it is built. The package works today without it.

## 1. The page as a component

**Problem.** `OpenApi.page_route` answers with a page of HTML written here, which loads Swagger UI
or Scalar from jsDelivr: it isn't a page of the app's, so it has none of its layout, look or
middleware's markup. TODO.md has it among the admin pages to turn into Roc Solid pages (D-167).

**Recommended.** A component that shows the document (`<ApiReference url="/openapi.json" />`) in a
`+page.rocx` of the app's, the viewer loaded as the page's script; `page_route` goes once the docs
site and the examples use it.

## 2. `Api.tags`, for packages/mcp and packages/ai

packages/mcp's PROPOSALS.md 3: rocx writes the tag names a union's schema is tried with only inside
`Api.openapi`, so a tool's schema has none. Writing them as `Api.tags` (still only for an app whose
code names them) would serve both.
