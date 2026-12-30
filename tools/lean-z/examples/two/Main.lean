import Numbers

def nextEven (x : UInt64) : UInt64 := twice (x + 1)

theorem nextEven_twenty : nextEven 20 = 42 := rfl

#eval nextEven 20
