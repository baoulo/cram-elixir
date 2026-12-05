# Security

CRAM parsers accept untrusted bytes. Report parse crashes, unbounded allocation, and cases where sequence data appears in an error or log.

## Supported use

This repository is a staged implementation. Do not point it at patient data. Fixtures in this repo are synthetic.

## Reporting

Open a private report with the maintainer of this repository. Include the library commit, the input that triggered the issue if it is synthetic, and the Elixir/OTP versions. Do not attach patient-derived sequences or identifiers.

## Defaults that matter

- `CRAM.Reference.Refget` does not connect unless the caller passed `allow_network: true`. Default open options do not build it.
- Reads above the configured maximum return `{:error, %CRAM.Error{reason: :allocation_limit}}` instead of allocating that buffer.
- Error `reason` atoms are not created from file contents.
