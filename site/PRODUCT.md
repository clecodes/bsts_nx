# Product

## Register

brand

## Users

First, anyone curious: a person with a high school education and no training in
math, statistics or programming. They should be able to say what BstsNx does
after reading the front page, and follow every example without looking up a
word.

Second, programmers deciding whether to use the library. They get the technical
names ("What the experts call it"), the code behind each page, `/start` and the
second half of `/trust/honesty`.

## Product Purpose

A public marketing/tutorial/showcase site for BstsNx (Bayesian Structural Time
Series in pure Elixir). It exists to prove the library works by running it
live, server-side, on every page — not to describe it in prose. Every demo
uses made-up data with a known answer, estimates it, then shows the real answer
next to the estimate. Success looks like a visitor who can explain the idea to a
friend: learn what's normal, predict what would have happened, compare. A
programmer also leaves with a clear path (`/start`) to trying it.

## Brand Personality

Honest and rigorous. Plain-spoken like the source livebooks: "The black line
is what actually happened." Never hypes — "blazingly", "powerful",
"seamless", and "magic" are banned words. Uncertainty is a feature, not
something to hide: verdicts say things like "Can't tell. This could easily be
luck." Things are called what they are, with real names and dates. The register is a technical report that happens to
be interactive, not a sales pitch.

## Anti-references

- Generic SaaS gradient-hero template: big number + small label + gradient
  accent, fabricated big-number stat blocks, stock illustrations.
- Enterprise navy-and-gold corporate / data-vendor look.
- Flashy fintech/crypto aesthetic: neon-on-black, glassmorphism, hype-driven
  copy.

## Design Principles

- Show, don't tell: every claim on the site is a live computation the visitor
  just watched run, never a screenshot or a hardcoded number.
- Show the real answer: made-up data with a known answer, shown after the
  estimate, on every demo.
- Simple first: everyday words, then more detail, then the technical names. See
  "Copy voice" in [DESIGN_CONTRACT.md](DESIGN_CONTRACT.md).
- One accent, one meaning: the "lift" color is reserved exclusively for
  estimated effects; the "truth" color exclusively for planted ground truth.
  Semantic color is never decorative.
- Non-linear by design: no forced funnel. A hub with three doors (Examples,
  How it works, Can I trust it?) that cross-link into each other; the story does not require a
  single reading order.
- Honesty over confidence: uncertainty (wide intervals, "can't tell"
  verdicts, forbidden-live latency tiers) is shown, not smoothed over.

## Accessibility & Inclusion

Standard WCAG AA. Keep the existing implementation intact: visible focus
states, `prefers-reduced-motion` respected (the line-draw figure animation is
gated on it), responsive down to 375px, sufficient contrast on the
graph-paper palette.
