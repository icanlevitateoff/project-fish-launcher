// FISH auth redirect: a fork of Sinum by Project Nova (see ../LICENSE.Sinum)
// Finds SetURL in a request's vtable by what its code does, because its slot moves
// between engine versions: 10 up to 27.11, 13 on 30.00, whose EOS SDK still has 10.
// No Windows headers here, so it can be tried on a game's exe outside the game.

#pragma once

#include <cstddef>
#include <cstdint>
#include <cstring>

namespace Slots
{
	// The number of bytes to look at in the function at Code, 0 if it isn't a known function
	using SizeFn = size_t (*)(const uint8_t* Code);

	// GetURL copies the url out of the request: lea rdx, [rcx + offset]. Returns the offset, 0 if there is none.
	inline int32_t UrlOffset(const uint8_t* GetURL, size_t Size)
	{
		for (size_t i = 0; i + 4 <= Size; i++)
		{
			if (GetURL[i] != 0x48 || GetURL[i + 1] != 0x8D)
				continue;

			int32_t Offset = 0;
			if (GetURL[i + 2] == 0x91 && i + 7 <= Size)
				memcpy(&Offset, GetURL + i + 3, 4);
			else if (GetURL[i + 2] == 0x51)
				Offset = static_cast<int8_t>(GetURL[i + 3]);
			if (Offset > 0)
				return Offset;
		}
		return 0;
	}

	// SetURL copies the new url to the same place: add rcx, offset
	inline bool WritesUrl(const uint8_t* Code, size_t Size, int32_t Offset)
	{
		for (size_t i = 0; i + 4 <= Size; i++)
		{
			if (Code[i] != 0x48)
				continue;
			if (Code[i + 1] == 0x81 && Code[i + 2] == 0xC1 && i + 7 <= Size && memcmp(Code + i + 3, &Offset, 4) == 0)
				return true;
			if (Code[i + 1] == 0x83 && Code[i + 2] == 0xC1 && Offset < 0x80 && Code[i + 3] == Offset)
				return true;
		}
		return false;
	}

	// Returns SetURL's slot, or -1 if it can't be told
	inline int FindSetURL(const uint8_t* const* VTable, int GetURLIndex, int Usual, SizeFn SizeOf)
	{
		const auto Offset = UrlOffset(VTable[GetURLIndex], SizeOf(VTable[GetURLIndex]));
		if (!Offset)
			return -1;
		if (WritesUrl(VTable[Usual], SizeOf(VTable[Usual]), Offset))
			return Usual;

		// The setters come right after the getters and the destructor. ProcessRequest is at 21 or later.
		int Found = -1;
		for (int i = GetURLIndex + 1; i < 20; i++)
		{
			if (!WritesUrl(VTable[i], SizeOf(VTable[i]), Offset))
				continue;
			if (Found != -1)
				return -1;
			Found = i;
		}
		return Found;
	}
}
