local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local path = arg[1] or (here .. "/../test/rows.parquet")

local function account(path)
	local facts = pqt.info(path)
	local size = facts.size_bytes
	local index = facts.page_index_bytes + facts.bloom_filter_bytes

	print(string.format("file            %s", path))
	print(string.format("  size          %d", size))
	print(string.format("  footer        %d   (%.1f%%)", facts.metadata_bytes, 100 * facts.metadata_bytes / size))
	print(string.format("  index region  %d   (%.1f%%)", index, 100 * index / size))
	print(string.format("  chunks        %d   (%.1f%%)", facts.column_bytes, 100 * facts.column_bytes / size))
	print(string.format("    dictionary  %d", facts.dictionary_bytes))
	print(string.format("    data pages  %d", facts.data_bytes))
	print(string.format("  bloom filter  %d   (%d 个)", facts.bloom_filter_bytes, facts.bloom_filter_count))
	print(string.format("  row groups    %d   rows %d", facts.row_groups, facts.rows))
	print(string.format("  pages         %d", facts.page_count))
	print()
	print(string.format("  %-12s%-8s%8s%8s%8s%7s  encodings", "column", "codec", "chunk", "dict", "data", "pages"))
	for _, column in pqt.columns(path).columns do
		print(string.format("  %-12s%-8s%8d%8d%8d%7d  %s",
			column.name, column.compression, column.bytes,
			column.dictionary_bytes, column.data_bytes, column.page_count,
			table.concat(column.encodings, ",")))
	end
	return facts
end

if io.exists(path) then
	account(path)
end
