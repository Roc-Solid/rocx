# file-storage

Files for a Roc Solid app's server, kept in a bucket whose URL says where: any S3 (rustfs or MinIO
in development; R2, AWS or another in production), a directory beside the server, or the server's
memory (for tests). It puts, reads (whole or a range at a time), describes and deletes files; uploads
large ones in parts; makes signed URLs a browser uploads or downloads with; and serves a file of any
size as the answer to a request, without reading it into Roc. The URL picks the backend, and the
code is the same for each.

The docs site's [File storage page](https://roc-solid.github.io/ecosystem/file-storage) is the reference: a
bucket's URL for each backend, keeping and reading a file, large files in parts, signed links,
serving a file, the errors, every function, how it works and is tested, and what isn't there yet.

## Installing it

Name the package in the server's header, beside the platform:

```roc
app [program] { pf: platform "../server/platform/main.roc", file_storage: "../packages/file-storage/main.roc" }
```

```roc
import pf.Env
import file_storage.FileStorage

bucket = FileStorage.from_url(Env.var!("STORAGE_URL") ?? "")?
FileStorage.put!(bucket, "images/${id}", bytes, { content_type: "image/jpeg" })?
```

Only an app on the server platform can use it; the browser's half never imports it. It has no
plugin. The app keeps its bucket's URL in a variable of its own choosing:

| Variable | What it is |
|---|---|
| `STORAGE_URL` (or any name the app reads) | The bucket: `s3://KEY:SECRET@host/bucket?region=…`, `file:data/uploads?secret=…` (a directory beside the server) or `memory:` (the server's memory, for tests). |

For signed URLs on a directory or memory bucket, the app writes one route file, at `/_storage`,
where the links point (or at another path, given to `signed_url!` as `at`):

```roc
# routes/_storage/+server.roc
import file_storage.FileStorage

respond! = |{ request, .. }| FileStorage.signed_route!(request, "STORAGE_URL")   # the bucket STORAGE_URL names
```

## API

Everything is in the `FileStorage` module. A key is a file's name in the bucket, `/`s included
(`videos/41`); bytes are `List(U8)`.

| Function | Answers | Errors |
|---|---|---|
| `from_url(url)` | `Bucket` | `StorageErr` |
| `put!(bucket, key, bytes, { content_type })` | `{}`; replaces what was there | `S3Err`, `StorageErr` |
| `put_upload!(bucket, key, upload)` | `{}`; a file a form sent (`Server.file(request, "photo")`), its type the browser's (`application/octet-stream` if it gave none) | `S3Err`, `StorageErr` |
| `get!(bucket, key)` | `List(U8)`, the whole file (on S3, 64 MiB at most: `StorageErr` beyond) | `NotFound`, `S3Err`, `StorageErr` |
| `get_range!(bucket, key, { offset, length })` | `{ bytes, size }`: up to `length` bytes from `offset`, and the file's whole size | `NotFound`, `S3Err`, `StorageErr` |
| `head!(bucket, key)` | `Info`: `{ size, content_type, etag }` (the ETag without quotes) | `NotFound`, `S3Err`, `StorageErr` |
| `delete!(bucket, key)` | `{}`; a file that isn't there is `Ok` | `S3Err`, `StorageErr` |
| `start_upload!(bucket, key, { content_type })` | the upload's id | `S3Err`, `StorageErr` |
| `upload_part!(bucket, key, upload, number, bytes)` | the part's ETag; `number` is 1 to 10,000, and sending a number again replaces that part | `NotFound`, `S3Err`, `StorageErr` |
| `finish_upload!(bucket, key, upload, [{ number, etag }, …])` | `{}`; the parts listed, in any order, joined by number; a part not listed is dropped | `NotFound`, `S3Err`, `StorageErr` |
| `abort_upload!(bucket, key, upload)` | `{}`; the upload and its parts gone; one that isn't there is `Ok` | `S3Err`, `StorageErr` |
| `signed_url!(bucket, key, { method, expires_s, at })` | a URL for that one request (`method: Get` or `Put`), valid for 1 s to a week; on a directory or memory bucket, to the app's route at `at` (`/_storage` unless given) | `BadExpiry`, `StorageErr` |
| `serve!(bucket, key, request, { content_type, cache_control })` | a `Server.Response` ([Serving one](https://roc-solid.github.io/ecosystem/file-storage#serve)) | none: a 404 for a missing file |
| `check!(bucket)` | `{}` if the bucket answers | `S3Err`, `StorageErr` |
| `said(refusal)` | an `S3Err`'s refusal as a line: `403 SignatureDoesNotMatch: …` | |
| `signed_route!(request, env)` | the answer to a signed URL of the directory or memory bucket whose URL is the environment variable `env` (`"STORAGE_URL"`), for `routes/_storage/+server.roc` (or the route at `signed_url!`'s `at`) | none: a 403, 404 (an S3 bucket's), 405 or 503, or a 400 for a `PUT` that couldn't be kept ([Signed links](https://roc-solid.github.io/ecosystem/file-storage#signed)) |

Types: `Bucket` (`[S3(S3.Bucket), Kept({ root, secret })]`), `Refusal` (`{ status, code, message }`),
`Info`, `LinkOpts` (`{ method, expires_s, at ?? "/_storage" }`).

## On a phone

Nothing runs on the phone. The buckets are the server's: a phone app's pages reach files through
their server's answers (`serve!`) and the links it makes (`signed_url!`), as a browser's pages do.
The package has no script, `Browser.call!` or custom element, so there is no native half to write.
