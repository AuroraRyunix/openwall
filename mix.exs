defmodule Openwall.MixProject do
  use Mix.Project

  def project do
    [
      app: :openwall,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers()
    ]
  end

  def application do
    [mod: {Openwall.Application, []}, extra_applications: [:logger, :crypto]]
  end

  defp deps do
    [
      {:phoenix, "~> 1.8.9"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_view, "~> 1.2.0"},
      {:bandit, "~> 1.14"},
      {:jason, "~> 1.2"},
      {:exqlite, "~> 0.39.0"},
      {:lazy_html, ">= 0.1.0", only: :test}
    ]
  end
end
