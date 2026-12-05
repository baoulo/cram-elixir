defmodule CRAM.DocsTest do
  use ExUnit.Case, async: true

  doctest CRAM
  doctest CRAM.Alignment
  doctest CRAM.Block
  doctest CRAM.Container
  doctest CRAM.Crai
  doctest CRAM.Error
  doctest CRAM.FileDefinition
  doctest CRAM.Handle
  doctest CRAM.Header
  doctest CRAM.Header.Sequence
  doctest CRAM.Info
  doctest CRAM.Metadata
  doctest CRAM.Options
  doctest CRAM.Reference
  doctest CRAM.Reference.Cache
  doctest CRAM.Reference.Local
  doctest CRAM.Reference.MD5
  doctest CRAM.Reference.Refget
  doctest CRAM.ReferenceProvider
  doctest CRAM.SliceHeader
  doctest CRAM.Source
  doctest Mix.Tasks.Cram.Info
  doctest Mix.Tasks.Cram.Tutorials
end
