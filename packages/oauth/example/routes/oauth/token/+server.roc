import oauth.OAuth
import ../../../Accounts

## POST /oauth/token: the token endpoint (packages/oauth), a code or a refresh token in, tokens out,
## while the person who approved the agent may still let it act (`Accounts.may_connect!`).
respond! = |{ request, .. }| OAuth.token_route!(request, { allowed!: Accounts.may_connect! })
