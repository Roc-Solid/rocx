# transition, transition:in, transition:out and transition:move are a Transition the element plays,
# computed if it reads anything; transition:move with the key that makes it the same element in
# another list. A component's prop of that name is its own.
import Card
both = Html.element("li", [Html.transition(Both, Transition.fade), Html.transition(In, Transition.fly({ x: 0.0, y: 8.0 })), Html.transition(Out, Transition.fade.ms(100)),], [Html.text("Hi"),])
computed = Html.element("rect", [Html.transition_of(Out, || Transition.grow(if (bar!().value < 0.0) Top else Bottom)),], [])
moved = Html.element("li", [Html.key(card.id), Html.transition(Move, Transition.glide),], [Html.text("Hi"),])
moved_key = Html.element("li", [Html.key_of(|| card!().id), Html.transition(Move, Transition.glide),], [Html.text("Hi"),])
moved_computed = Html.element("li", [Html.transition_of(Move, || if (fast!()) Transition.glide.ms(100) else Transition.glide),], [Html.text("Hi"),])
prop = Html.component(|| Card.view!({ transition: || t, }))

# rocx: generated from transitions.rocx: edit that file, not this one. Line N here is line N there.
