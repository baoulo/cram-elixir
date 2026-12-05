defmodule CRAM.TutorialsTest do
  use ExUnit.Case, async: false

  alias Mix.Tasks.Cram.Tutorials

  test "tutorial fences parse and run" do
    assert :ok = Tutorials.run([])
  end
end
