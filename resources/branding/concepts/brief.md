# Inkora icon exploration

## Brief

Inkora is a native macOS Chinese input method. The icon should feel calm, precise,
crafted and compact. It must read in a 16–22 point input-source menu as a single
silhouette and also support a colored application tile. The existing identity is
the name Inkora / 持光; there is no established symbol to preserve. Assume a short
English display name, no font dependency, no stock art and no copied Rime mark.

Category references were studied from the logo-design library: Pagekit, Framer,
Patreon and Kotlin. They illustrate negative space and compact geometry, not
source artwork. Common keyboard, chat-bubble and fountain-pen-nib silhouettes,
blue gradients and generic sparkle motifs are avoided.

## Concept longlist

1. Inkfold: two cut strokes suggest a folded ink ribbon and a clear opening.
2. Lightpoint: a diamond dot above a custom I connects ink to held light.
3. Inkseal: a compact stamp reveals a geometric K in negative space.
4. Lantern: an arch shelters a beam; rejected after rendering as too headphone-like.
5. Aperture: a broken circle reveals a cursor; too close to camera marks.
6. Linebreak: two offset horizontal strokes turn into an I; weak at 16 px.
7. Inkbridge: two rising strokes meet above an open baseline; too architectural.
8. Paperturn: a folded corner reveals a square of light; generic document reading.
9. Quiet cursor: a bracket with an offset dot; too close to editor branding.
10. Typegate: a narrow opening in a square suggests text entering a document;
    less distinctive than the free-standing Inkfold.

Inkfold, Lightpoint and Inkseal span abstract, letterform and emblem directions.
Inkfold is recommended for its clear opening, asymmetry and small-size silhouette.
Lightpoint is deliberately narrower; Inkseal is familiar and highly legible but
its stamp shape is less distinctive.

## Review

Version 1 was audited and rendered. Version 2 enlarged Inkfold, replaced the
headphone-like Lantern, and corrected Inkseal's diagonal angles. Version 2 was
then audited, rendered and visually inspected at large and actual 64/32/16 px
sizes. No live text, embedded raster, filters or strokes occur in the marks.
Presentation labels are typeset separately and are not part of the icon artwork.

The user chooses a direction before production exports or application-icon
integration, following the logo-design concept checkpoint. These are unselected
concepts, not installed branding assets.

## Round 2: softer writing forms

The user rejected the first three directions on 2026-12-04. No first-round icon
was installed. The new exploration assumes a preference for softer, more organic
forms and tests that assumption with three distinct proposals. The concise Inkora
input-source name is already installed and is independent of this exploration.

New longlist: Inkmoon (a tapered crescent holding light), Script (an original
four-stroke 文), Inkwell (an ink drop with an i counter), Paperleaf (a curled
paper leaf), Quiet Tide (a flowing line), Warm Window (a softly lit opening),
Inkbud (two rounded brush leaves), Orbit (a dot inside an incomplete circle),
Writing Bird (two curved wings), and Soft Seal (a rounded single-character seal).
Script is recommended for its immediate Chinese-writing association and legible
small-size silhouette. Inkmoon and Inkwell provide abstract alternatives.
Quiet Tide was excluded because the two-wave treatment resembled existing
software branding. The library's Gnome, Basecamp, Apple and Twitter marks were
reviewed only to study organic contours and avoid familiar silhouettes.

The new sources are in `round2/`. Version 1 was audited and inspected in
grayscale at 64/32/16 px. Version 2 closes the Script junction, softens Inkwell's
apex and refines Inkmoon's terminal. All three version-2 SVG audits report no
issues. Their rendered single-color silhouettes and colored application contexts
were visually inspected. Colored tiles are presentation concepts, not final
application exports. The overview is `.zig-cache/inkora-branding/round2/concepts.png`.
Production exports and installation remain pending the user's selected direction.

The user subsequently selected Script / Wenxin (文心). Its approved production
masters and platform exports are in `../wenxin/`; see that directory's usage
notes and the roadmap for installed verification. Inkmoon and Inkwell remain
unused concepts. Direction selection does not establish physical menu acceptance.
