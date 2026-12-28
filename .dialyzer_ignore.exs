# Dialyzer warnings to ignore (matched by dialyxir).
#
# Gettext 1.0 + Expo 1.1 generate a `Gettext.Plural.plural/2` call against Expo's
# *opaque* `PluralForms` struct inside the generated backend (`use Gettext.Backend`)
# once the catalogues hold a plural (`ngettext`) entry, which Dialyzer reports as
# `call_without_opaque` at `gettext.ex:1`. It is a known upstream false positive in
# code we don't author, scoped to the backend module and that one warning type,
# the same skip as the other `phoenix_kit_*` packages with their own backend.
#
# Any other entry covering a not-yet-released core API is removed the moment the
# floor moves to the release that adds it; `list_unused_filters: true` in mix.exs
# flags an entry that no longer matches.
[
  {"lib/phoenix_kit_posts/gettext.ex", :call_without_opaque}
]
