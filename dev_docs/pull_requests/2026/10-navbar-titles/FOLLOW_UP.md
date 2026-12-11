# Review follow-up

- **Group search: fixed.** `list_user_groups/2` takes `:search`, matching the
  name or the description. The form also gained `phx-submit`: without it the
  browser submitted the form itself on Enter, reloading the page and losing the
  search. Test: `test/integration/group_search_test.exs`.
