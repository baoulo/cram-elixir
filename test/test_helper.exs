exclude = if System.find_executable("samtools"), do: [], else: [:samtools]
ExUnit.start(exclude: exclude)
