import slack.Slack

## POST /slack/events: where Slack's Events API sends the bot's events (the URL in the Slack app's
## Event Subscriptions), checked against SLACK_SIGNING_SECRET.
respond! = |{ request, .. }| Slack.events_route!(request)
