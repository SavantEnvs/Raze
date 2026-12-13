// Fuzz Raze's resource-container layer (FileSys): every container format a mod/game file can be
// (zip/pk3 incl. all zip compression methods, 7z, wad, grp, rff, pak, ssi, hog, mvl, whres) is
// detected by FResourceFile::OpenResourceFile and each entry is then read (decompressed/decrypted).
#include <cstdint>
#include <cstddef>
#include "resourcefile.h"

using namespace FileSys;

// The engine marks its main thread once at startup (FileSystem::InitMultipleFiles); entry readers
// are then views into the container's own (here: in-memory) reader instead of re-opening the file.
extern "C" int LLVMFuzzerInitialize(int *, char ***)
{
	SetMainThread();
	return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	FileReader fr;
	if (!fr.OpenMemory(data, size)) return 0;
	FResourceFile *rf = nullptr;
	try
	{
		// containeronly=true: skip the single-lump fallback, which accepts anything without parsing it.
		rf = FResourceFile::OpenResourceFile("fuzz.pk3", fr, true);
	}
	catch (const FileSystemException &) { rf = nullptr; }
	if (rf == nullptr) return 0;
	for (int i = 0; i < rf->EntryCount() && i < 64; i++)
	{
		try
		{
			(void)rf->getName(i);
			auto fd = rf->Read(i);
			(void)fd;
		}
		catch (const FileSystemException &) {}
	}
	delete rf;
	return 0;
}
