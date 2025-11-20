defmodule CacheMeIfYouCan.MixProject do
  use Mix.Project

  def project do
    [
      app: :cache_me_if_you_can,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description: "Computed properties for Phoenix LiveView",
      name: "CacheMeIfYouCan",
      package: package(),
      docs: docs(),
    ]
  end

  defp docs do
    [
      source_url: "https://github.com/GrammAcc/cache-me-if-you-can",
      main: "readme",
      extras: ["README.md"],
    ]
  end

  defp package do
    [
      maintainers: ["Dalton Lang"],
      licenses: ["MIT"],
      links: %{"GitHub" => "https://github.com/GrammAcc/cache-me-if-you-can"},
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:phoenix_live_view, "~> 1.0"},
      {:freedom_formatter, ">= 2.1.3", only: [:dev, :test]},
      {:ex_doc, "~> 0.39", only: [:dev]},
    ]
  end

  def cli do
    [
      default_env: :dev,
      preferred_envs: ["hex.publish": :prod],
    ]
  end
end
