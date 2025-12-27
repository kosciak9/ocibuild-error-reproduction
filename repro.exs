# Reproduction for ocibuild long filename bug
# Run with: mix run repro.exs

defmodule LongFilenameBugRepro do
  @moduledoc """
  Demonstrates that ocibuild_tar silently truncates filenames > 100 characters,
  causing modules to be missing from the container image.
  """

  # The module we created with a 101-character .beam filename
  @long_module AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options

  def run do
    IO.puts("""
    ============================================================
    ocibuild_tar long filename bug reproduction
    ============================================================
    """)

    # Step 1: Show the module works before packing
    IO.puts("STEP 1: Verify module works before packing")
    IO.puts("─────────────────────────────────────────────")
    result = @long_module.hello()
    IO.puts("Called #{inspect(@long_module)}.hello()")
    IO.puts("Result: #{inspect(result)}\n")

    # Step 2: Get the actual .beam file
    IO.puts("STEP 2: Locate the compiled .beam file")
    IO.puts("─────────────────────────────────────────────")
    beam_path = :code.which(@long_module)
    beam_filename = Path.basename(to_string(beam_path))
    beam_content = File.read!(beam_path)

    IO.puts("Beam file: #{beam_path}")
    IO.puts("Filename: #{beam_filename}")
    IO.puts("Filename length: #{byte_size(beam_filename)} bytes (ustar limit: 100)")
    IO.puts("File size: #{byte_size(beam_content)} bytes\n")

    # Step 3: Pack it with ocibuild_tar
    IO.puts("STEP 3: Pack the .beam file with ocibuild_tar")
    IO.puts("─────────────────────────────────────────────")
    tar_path = "/app/lib/ocibuild_bug_repro/ebin/#{beam_filename}"
    tar_data = :ocibuild_tar.create([{tar_path, beam_content, 0o644}])
    IO.puts("Created tar archive (#{byte_size(tar_data)} bytes)")

    # Step 4: Extract and analyze what's in the tar
    IO.puts("\nSTEP 4: Analyze tar contents")
    IO.puts("─────────────────────────────────────────────")

    # Find the file entry header (typeflag = '0' for regular file)
    file_header = find_file_header(tar_data)

    <<name_field::binary-size(100), _mode::binary-size(8), _uid::binary-size(8),
      _gid::binary-size(8), size_field::binary-size(12), _mtime::binary-size(12),
      _chksum::binary-size(8), _typeflag::binary-size(1), _linkname::binary-size(100),
      _magic::binary-size(6), _version::binary-size(2), _uname::binary-size(32),
      _gname::binary-size(32), _devmajor::binary-size(8), _devminor::binary-size(8),
      prefix_field::binary-size(155), _::binary>> = file_header

    stored_name = String.trim_trailing(name_field, <<0>>)
    stored_prefix = String.trim_trailing(prefix_field, <<0>>)

    stored_size =
      size_field |> String.trim_trailing(<<0>>) |> String.trim() |> String.to_integer(8)

    reconstructed_path =
      if stored_prefix == "", do: stored_name, else: "#{stored_prefix}/#{stored_name}"

    expected_path = "." <> tar_path

    IO.puts("Name field: #{inspect(stored_name)}")
    IO.puts("Name field length: #{byte_size(stored_name)} bytes")
    IO.puts("Prefix field: #{inspect(stored_prefix)}")
    IO.puts("Stored file size: #{stored_size} bytes")
    IO.puts("")
    IO.puts("Reconstructed path: #{inspect(reconstructed_path)}")
    IO.puts("Expected path:      #{inspect(expected_path)}")

    # Step 5: Show the bug
    IO.puts("\nSTEP 5: Bug analysis")
    IO.puts("─────────────────────────────────────────────")

    if reconstructed_path == expected_path do
      IO.puts("PASS: Path stored correctly (no bug)")
    else
      IO.puts("BUG CONFIRMED: Path was truncated!")
      IO.puts("")
      IO.puts("Expected filename: #{beam_filename}")
      IO.puts("Stored as:         #{Path.basename(stored_name)}")
      IO.puts("Lost: #{byte_size(expected_path) - byte_size(reconstructed_path)} bytes from path")

      # Step 6: Demonstrate that module can't be loaded with truncated name
      IO.puts("\nSTEP 6: Demonstrate module loading failure")
      IO.puts("─────────────────────────────────────────────")

      # Extract the file content from tar
      extracted_content = extract_file_content(tar_data, file_header, stored_size)

      # Write to a temp directory simulating what container would see
      tmp_dir = Path.join(System.tmp_dir!(), "ocibuild_repro_#{:rand.uniform(100_000)}")
      File.mkdir_p!(tmp_dir)

      # This is what the container would see - the truncated filename
      truncated_filename = Path.basename(stored_name)
      extracted_path = Path.join(tmp_dir, truncated_filename)
      File.write!(extracted_path, extracted_content)

      IO.puts("Container would have: #{truncated_filename}")
      IO.puts("Container needs:      #{beam_filename}")
      IO.puts("")

      # Spawn a separate process that only has access to the truncated file
      # to prove the module cannot be loaded
      module_atom = inspect(@long_module)

      test_script = """
      # This script runs in isolation to test module loading
      Code.prepend_path("#{tmp_dir}")

      case :code.load_file(#{module_atom}) do
        {:module, _} -> IO.puts("LOADED")
        {:error, reason} -> IO.puts("ERROR:\#{reason}")
      end
      """

      test_script_path = Path.join(tmp_dir, "test_load.exs")
      File.write!(test_script_path, test_script)

      {output, _exit_code} = System.cmd("elixir", [test_script_path], stderr_to_stdout: true)
      output = String.trim(output)

      IO.puts("Module load test result: #{output}")
      IO.puts("")

      if String.contains?(output, "ERROR:") do
        IO.puts("""
        ============================================================
        CONCLUSION: The bug is confirmed!

        The module's .beam file was silently truncated from:
          #{beam_filename}
        to:
          #{truncated_filename}

        When the BEAM VM tries to load the module, it looks for:
          #{beam_filename}
        but only finds:
          #{truncated_filename}

        This causes runtime crashes like:
          Runtime terminating during boot ({load_failed,
            ['Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options']})
        ============================================================
        """)
      end

      # Cleanup
      File.rm_rf!(tmp_dir)
    end
  end

  defp find_file_header(tar_data) do
    for <<chunk::binary-size(512) <- tar_data>>, reduce: nil do
      nil ->
        <<_::binary-size(156), typeflag, _::binary>> = chunk
        if typeflag == ?0, do: chunk, else: nil

      found ->
        found
    end
  end

  defp extract_file_content(tar_data, file_header, size) do
    # Find position of file_header in tar_data, content follows it
    chunks = for <<chunk::binary-size(512) <- tar_data>>, do: chunk
    header_index = Enum.find_index(chunks, &(&1 == file_header))
    content_start = (header_index + 1) * 512
    binary_part(tar_data, content_start, size)
  end
end

LongFilenameBugRepro.run()
