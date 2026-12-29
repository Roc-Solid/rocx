import ../../../../Accounts

## The phone app's sign-in, through a browser tab and back (packages/auth's D-144).
respond! = |{ request, params, .. }| Accounts.steps.app_route!(request, params.step)
