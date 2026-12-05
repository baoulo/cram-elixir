defmodule CRAM.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/baoulo/cram-elixir"

  def project do
    [
      app: :cram,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      aliases: aliases(),
      description: "Read CRAM 3.0 and 3.1 alignment files from Elixir.",
      package: package(),
      docs: docs(),
      dialyzer: [
        plt_add_apps: [:mix],
        ignore_warnings: "dialyzer.ignore-warnings"
      ],
      source_url: @source_url,
      test_coverage: [summary: [threshold: 0]]
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto, :public_key, :ssl, :inets]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:rustler, "~> 0.38.0", optional: true, runtime: false},
      {:rustler_precompiled, "~> 0.10"},
      {:stream_data, "~> 1.2", only: [:dev, :test]},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.38", only: :dev, runtime: false},
      {:benchee, "~> 1.3", only: :dev, runtime: false},
      {:doctor, "~> 0.23", only: [:dev, :test], runtime: false}
    ]
  end

  # Keep this list aligned with the Mix steps in `.github/workflows/ci.yml`.
  defp aliases do
    [
      ci: &ci/1
    ]
  end

  defp package do
    [
      name: "cram",
      licenses: ["MIT"],
      maintainers: ["Thanos Vassilakis"],
      links: %{
        "GitHub" => @source_url,
        "CRAM 3.1 specification" => "https://samtools.github.io/hts-specs/CRAMv3.pdf"
      },
      files: ~w(
        lib
        native/cram_nif/Cargo.toml
        native/cram_nif/Cargo.lock
        native/cram_nif/src
        checksum-*.exs
        mix.exs
        README.md
        CHANGELOG.md
        LICENSE
        docs/elixir-cram.jpeg
        docs/site
        docs/quick-start.md
        docs/guide.md
        docs/compatibility.md
        docs/spec-coverage.md
      )
    ]
  end

  defp docs do
    [
      main: "readme",
      source_url: @source_url,
      source_ref: "v#{@version}",
      # README links docs/elixir-cram.jpeg. ExDoc copies this directory there.
      assets: %{"docs/site" => "docs"},
      extras: [
        "README.md": [title: "CRAM"],
        "docs/quick-start.md": [title: "Quick Start"],
        "docs/guide.md": [title: "Guide"],
        "docs/compatibility.md": [title: "Compatibility"],
        "docs/spec-coverage.md": [title: "Specification coverage"],
        "CHANGELOG.md": [title: "Changelog"]
      ]
    ]
  end

  defp ci(_) do
    steps = [
      {"compile --warnings-as-errors", :dev},
      {"format --check-formatted", :dev},
      {"credo --strict", :dev},
      {"doctor", :dev},
      {"test --cover", :test},
      {"docs --warnings-as-errors", :dev}
    ]

    Enum.each(steps, &run_mix/1)

    Enum.each(
      [
        ~w(fmt --check),
        ~w(clippy --all-targets -- -D warnings),
        ~w(test)
      ],
      &run_cargo/1
    )

    Mix.shell().info(
      IO.ANSI.format([:green, :bright, "\nAll verification checks passed!", :reset])
    )
  end

  defp run_mix({task, env}) do
    Mix.shell().info(IO.ANSI.format([:bright, "==> mix #{task}", :reset]))

    mix_executable =
      System.find_executable("mix") ||
        Mix.raise("Could not find `mix` executable on PATH")

    {_, exit_code} =
      System.cmd(mix_executable, String.split(task),
        env: [{"MIX_ENV", to_string(env)}],
        into: IO.stream(:stdio, :line),
        stderr_to_stdout: true
      )

    if exit_code != 0 do
      Mix.raise("mix #{task} failed (exit code #{exit_code})")
    end
  end

  defp run_cargo(args) do
    Mix.shell().info(IO.ANSI.format([:bright, "==> cargo #{Enum.join(args, " ")}", :reset]))

    cargo =
      System.find_executable("cargo") ||
        Mix.raise("Could not find `cargo` executable on PATH")

    {_, exit_code} =
      System.cmd(cargo, args,
        cd: "native/cram_nif",
        into: IO.stream(:stdio, :line),
        stderr_to_stdout: true
      )

    if exit_code != 0 do
      Mix.raise("cargo #{Enum.join(args, " ")} failed (exit code #{exit_code})")
    end
  end
end
