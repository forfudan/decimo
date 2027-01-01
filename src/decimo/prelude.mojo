# ===----------------------------------------------------------------------=== #
# Copyright 2025-2026 Yuhao Zhu
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
# ===----------------------------------------------------------------------=== #

"""
Provides a list of things that can be imported at one time.
The list contains the functions or types that are the most essential for a user.

You can use the following code to import them:

```mojo
from decimo.prelude import *
```
"""

import decimo
import decimo as dm
from decimo.bigdecimal.bigdecimal import BDec, BigDecimal, Decimal
from decimo.bigfloat.bigfloat import BFlt, BigFloat
from decimo.bigint.bigint import BigInt, BInt
from decimo.decimal128.decimal128 import Dec128, Decimal128
from decimo.errors import BaseError
from decimo.fixedpoint.fixed_point_decimal import FixedDec, FixedPointDecimal
from decimo.rounding_mode import (
    ROUND_CEILING,
    ROUND_DOWN,
    ROUND_FLOOR,
    ROUND_HALF_DOWN,
    ROUND_HALF_EVEN,
    ROUND_HALF_UP,
    ROUND_UP,
    RoundingMode,
)
