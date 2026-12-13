// Functional oracle tool (not a fuzz target): opens a resource container with Raze's FileSys and
// prints one line per entry: "<name> <size> <fnv1a-32 of the decompressed data>".
#include <cstdio>
#include <cstdint>
#include "resourcefile.h"

using namespace FileSys;

int main(int argc, char **argv)
{
	if (argc != 2) { fprintf(stderr, "usage: fs_list <container>\n"); return 2; }
	SetMainThread();  // as FileSystem::InitMultipleFiles does
	FResourceFile *rf = FResourceFile::OpenResourceFile(argv[1], true);
	if (!rf) { fprintf(stderr, "not a container: %s\n", argv[1]); return 1; }
	for (int i = 0; i < rf->EntryCount(); i++)
	{
		auto fd = rf->Read(i);
		uint32_t h = 2166136261u;
		for (size_t j = 0; j < fd.size(); j++) { h ^= fd.bytes()[j]; h *= 16777619u; }
		printf("%s %zu %08x\n", rf->getName(i), fd.size(), h);
	}
	delete rf;
	return 0;
}
