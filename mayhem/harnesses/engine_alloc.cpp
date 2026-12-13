// Engine glue for the standalone fuzz builds: m_alloc.cpp's M_Malloc/M_Realloc/M_Free wrap malloc
// and additionally report sizes to the script VM's garbage collector (dobjgc.h) and call
// I_FatalError on failure, both of which belong to the full game executable. These keep the
// allocation semantics (plain malloc/realloc/free, abort when out of memory) without the VM.
#include <cstdlib>
#include "m_alloc.h"

void *M_Malloc(size_t size)
{
	void *p = malloc(size);
	if (p == nullptr) abort();
	return p;
}

void *M_Realloc(void *memblock, size_t size)
{
	void *p = realloc(memblock, size);
	if (p == nullptr && size != 0) abort();
	return p;
}

void M_Free(void *block)
{
	free(block);
}
