// Fuzz Raze's stream decompressors (FileSys::OpenDecompressor): deflate/zlib, bzip2, lzma, xz,
// LZSS, implode, shrink and RFF decryption, as used for compressed container entries.
// Input layout: [method selector][flags][3-byte LE uncompressed length][compressed payload].
#include <cstdint>
#include <cstddef>
#include <vector>
#include "fs_files.h"
#include "fs_decompress.h"

using namespace FileSys;

static const int kMethods[] = {
	METHOD_DEFLATE, METHOD_ZLIB, METHOD_BZIP2, METHOD_LZMA, METHOD_XZ, METHOD_LZSS,
	METHOD_IMPLODE_0, METHOD_IMPLODE_2, METHOD_IMPLODE_4, METHOD_IMPLODE_6,
	METHOD_SHRINK, METHOD_RFFCRYPT,
};

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	if (size < 5) return -1;
	int method = kMethods[data[0] % (sizeof(kMethods) / sizeof(kMethods[0]))];
	// The caller always asks for exceptions or not; seekable/cached select the buffering wrappers.
	int flags = data[1] & (DCF_SEEKABLE | DCF_EXCEPTIONS | DCF_CACHED);
	// The uncompressed length comes from the container header (attacker controlled); cap at 1 MiB.
	FileReader::Size length = (data[2] | (data[3] << 8) | (data[4] << 16)) & 0xFFFFF;
	FileReader parent;
	if (!parent.OpenMemory(data + 5, size - 5)) return 0;
	try
	{
		FileReader dec;
		if (!OpenDecompressor(dec, parent, length, method, flags)) return 0;
		std::vector<uint8_t> buf(65536);
		FileReader::Size total = 0;
		while (total < length)
		{
			auto got = dec.Read(buf.data(), buf.size());
			if (got <= 0) break;
			total += got;
		}
	}
	catch (const FileSystemException &) {}
	return 0;
}
