defmodule PhoenixKitPosts.MixProject do
  use Mix.Project

  @version "0.9.0"
  @source_url "https://github.com/BeamLabEU/phoenix_kit_posts"

  def project do
    [
      app: :phoenix_kit_posts,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),

      # Hex
      description:
        "Social posts module for PhoenixKit — user posts, threaded comments, tags, boards, likes/dislikes, media, mentions, and scheduling",
      package: package(),

      # Dialyzer
      dialyzer: [
        plt_add_apps: [:phoenix_kit],
        ignore_warnings: ".dialyzer_ignore.exs",
        # Fail once a filter stops matching, so entries covering a
        # not-yet-released core API don't outlive the release that adds it.
        list_unused_filters: true
      ],

      # Docs
      name: "PhoenixKitPosts",
      source_url: @source_url,
      docs: docs()
    ]
  end

  def application do
    [
      extra_applications: [:logger, :phoenix_kit]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp aliases do
    [
      quality: ["format", "credo --strict", "dialyzer"],
      "quality.ci": ["format --check-formatted", "credo --strict", "dialyzer"],
      precommit: [
        "compile --force --warnings-as-errors",
        "deps.unlock --check-unused",
        # Scan for retired Hex deps. Run via `cmd` so Hex bootstraps in a fresh
        # process — the hex.* archive tasks aren't resolvable via Mix.Task.run
        # inside an alias.
        "cmd mix hex.audit",
        "quality.ci"
      ]
    ]
  end

  # Swaps a Hex pin for a local checkout when PHOENIX_KIT_PATH is set, so this
  # module's suite can run against uncommitted core without publishing it.
  # Unset means the published pin, so `mix hex.publish` and CI are unaffected.
  defp pk_dep(app, requirement, opts \\ []) do
    env_var = String.upcase(Atom.to_string(app)) <> "_PATH"

    case System.get_env(env_var) do
      nil when opts == [] -> {app, requirement}
      nil -> {app, requirement, opts}
      path -> {app, [path: path, override: true] ++ opts}
    end
  end

  defp deps do
    [
      # PhoenixKit provides the Module behaviour and Settings API — and the
      # migration chain that builds this module's tables, which is why the
      # integration suite cares which core resolves here.
      #
      # Floor 3.10.0, the first core with `PhoenixKitWeb.CSP` (the post
      # editor's nonces, called directly by `Web.CSP`) and the one whose
      # `Migrations.Postgres.Helpers.validate_prefix!/1` the module chain uses
      # unconditionally. Ceiling open through every core 3.x (see
      # test/core_pin_conformance_test.exs).
      pk_dep(:phoenix_kit, ">= 3.10.0 and < 4.0.0"),
      # Comments module for post detail page comments section. `Web.Details`
      # does an unguarded `use PhoenixKitComments.Embed` (first published in
      # 0.2.6), so the dep is hard; 0.5 is the line this release is built and
      # tested against.
      {:phoenix_kit_comments, "~> 0.5"},

      # The post editor (`Web.Edit` renders `Leaf` directly, with wiki links).
      # Declared here rather than left to core's transitive pin, which still
      # admits 0.4–0.9. Floor 0.10.1: 0.10.0 sanitizes what it renders and
      # writes typed text back as text rather than markdown syntax, and 0.10.1
      # stops dropping text typed right after a `[[wiki link]]` on save.
      # Open ceiling across later 0.x minors. `style_nonce` (0.13.5) is passed
      # without requiring it, a floor of 0.13.5 not resolving with core 3.5 and
      # 3.6: through `<.live_component module={Leaf}>` an older Leaf ignores the
      # assign without a warning (`<.leaf_editor>` would warn).
      {:leaf, ">= 0.10.1 and < 1.0.0"},

      # LiveView is needed for the admin pages.
      {:phoenix_live_view, "~> 1.1"},

      # Markdown rendering for the post detail page. Declared directly because
      # phoenix_kit dropped its transitive (now-retired) earmark dep in 1.7.161.
      {:mdex, "~> 0.13"},

      # Optional: add ex_doc for generating documentation
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},

      # Code quality
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      # `priv` ships the module's own gettext catalogs (priv/gettext/**/*.po)
      # AND the JS hook bundle (priv/static/assets/phoenix_kit_posts.js).
      # PhoenixKitPosts.Gettext is a compile-time backend, so the consuming app
      # compiles these catalogs from the tarball — omit `priv` and every non-English
      # translation silently falls back to the msgid. The bundle is resolved
      # through `:code.priv_dir/1` by core's :phoenix_kit_js_sources compiler,
      # so without `priv` the editor's media inserter is missing in the host.
      # Mirrors phoenix_kit core.
      files: ~w(lib priv .formatter.exs mix.exs README.md CHANGELOG.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "PhoenixKitPosts",
      # Tags in this repo are bare version numbers, not v-prefixed — a "v" ref
      # points at a tag that does not exist and 404s every HexDocs source link.
      source_ref: @version
    ]
  end
end
