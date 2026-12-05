defmodule CRAMTest do
  use ExUnit.Case, async: true

  test "version/0 is the project version" do
    assert CRAM.version() == "0.1.0"
  end
end
