import ../../Middlewares

## The agents' API: an access token of this server's, whose person may still let it act; any other
## request is a 401 saying where to get one (`Middlewares.agent`).
middleware = Middlewares.agent
