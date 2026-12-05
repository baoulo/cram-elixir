defmodule CRAM.ErrorTest do
  use ExUnit.Case, async: true

  test "message includes format, path, offset, and reason" do
    error =
      CRAM.Error.new(
        path: "example.cram",
        offset: 26,
        reason: :truncated,
        detail: "container header ended early"
      )

    message = Exception.message(error)
    assert message =~ "cram example.cram at offset 26"
    assert message =~ "truncated"
    assert message =~ "container header ended early"
  end

  test "omits an empty detail" do
    error = CRAM.Error.new(reason: :truncated)
    assert Exception.message(error) == "cram: truncated"
  end

  test "raising uses the same message" do
    assert_raise CRAM.Error, ~r/allocation_limit/, fn ->
      raise CRAM.Error, reason: :allocation_limit, detail: "block too large"
    end
  end
end
