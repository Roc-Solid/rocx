import ../Middlewares
Route_ApiSignInMailMiddleware := [].{
## Sign-in mail: 5 a minute from each client, and 5 an hour to each address.
middleware = Middlewares.mail_limit
}

# rocx: generated from ../routes/api/sign-in/mail/+middleware.roc: edit that file, not this one. Line N here is line N there.
