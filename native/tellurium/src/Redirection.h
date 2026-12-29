#pragma once
#include "pch.h"
#include "URL.h"

namespace Tellurium 
{
    namespace Redirection 
    {
        bool ShouldRedirect(URL& uri);
    }
}