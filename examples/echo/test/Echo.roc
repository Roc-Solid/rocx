## echo, tested (`rocx test examples/echo`): what its benchmark sends each endpoint comes back as it
## went. POST /echo answers the JSON string it was sent; POST /echo/json reads the order (order.json)
## into a record and writes it back, the same order with its fields in Roc's order; a body that
## isn't an order is refused before the endpoint runs.
import pf.Http
import pf.Test
import ../Shop
import "../order.json" as order_text : Str

Echo := [].{

	echoes_a_string = Test.define(
		"POST /echo answers the string it was sent, and says how long Roc took",
		|| {
			answer = Test.fetch!("/echo", { method: Post, body: Http.json("hello") })?
			expect answer.status == 200
			expect answer.text() == "\"hello\""
			# The benchmark reads Roc's time from server-timing.
			expect (answer.header("server-timing") ?? "").contains("dur=")
			Ok({})
		},
	)

	echoes_an_order = Test.define(
		"POST /echo/json answers the order it was sent, read and written again",
		|| {
			answer = Test.fetch!("/echo/json", { method: Post, headers: [{ name: "content-type", value: "application/json" }], body: Http.plain_text(order_text) })?
			expect answer.status == 200
			sent : Shop.Order
			sent = Json.parse(order_text)?
			back : Shop.Order
			back = answer.json()?
			expect back == sent
			# Written again, not passed through: Roc writes a record's fields in its own order.
			expect answer.text() != order_text
			Ok({})
		},
	)

	refuses_what_isnt_an_order = Test.define(
		"POST /echo/json refuses what isn't an order",
		|| {
			json = [{ name: "content-type", value: "application/json" }]
			missing = Test.fetch!("/echo/json", { method: Post, headers: json, body: Http.plain_text("{\"id\":\"order-1\"}") })?
			expect missing.status == 400
			expect missing.text().contains("customer")
			garbled = Test.fetch!("/echo/json", { method: Post, headers: json, body: Http.plain_text("{not json") })?
			expect garbled.status == 400
			Ok({})
		},
	)
}
