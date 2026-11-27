//! A bitmap of taken slots for the dynamic descriptor ring: one bit a slot
//! (1 = taken), 64 slots per word, so a search skips a whole word of taken
//! or free slots in one step (`trailing_zeros`) instead of one slot at a
//! time as the `Vec<bool>` it replaces did.

#[derive(Debug)]
pub(crate) struct Bits {
    words: Vec<u64>,
    len: usize,
}

impl Bits {
    /// `len` slots, all free.
    pub(crate) fn new(len: usize) -> Self {
        Self {
            words: vec![0; len.div_ceil(64)],
            len,
        }
    }

    /// Whether slot `i` is taken; `None` past the end.
    pub(crate) fn get(&self, i: usize) -> Option<bool> {
        (i < self.len).then(|| self.words[i / 64] >> (i % 64) & 1 == 1)
    }

    /// Marks slots `a..b` taken (`true`) or free (`false`).
    pub(crate) fn set_range(&mut self, a: usize, b: usize, taken: bool) {
        let b = b.min(self.len);
        let mut i = a;
        while i < b {
            let w = i / 64;
            let lo = i % 64;
            let hi = (b - w * 64).min(64);
            let mask = mask(lo, hi);
            if taken {
                self.words[w] |= mask;
            } else {
                self.words[w] &= !mask;
            }
            i = w * 64 + hi;
        }
    }

    /// How many of slots `a..b` are taken.
    pub(crate) fn count_taken(&self, a: usize, b: usize) -> usize {
        let b = b.min(self.len);
        let mut i = a;
        let mut n = 0;
        while i < b {
            let w = i / 64;
            let lo = i % 64;
            let hi = (b - w * 64).min(64);
            n += (self.words[w] & mask(lo, hi)).count_ones() as usize;
            i = w * 64 + hi;
        }
        n
    }

    /// The first slot in `from..hi` that is taken (`taken`) or free.
    fn next(&self, from: usize, hi: usize, taken: bool) -> Option<usize> {
        let hi = hi.min(self.len);
        let mut i = from;
        while i < hi {
            let w = i / 64;
            let word = if taken { self.words[w] } else { !self.words[w] };
            let bits = word & mask(i % 64, 64);
            if bits != 0 {
                let at = w * 64 + bits.trailing_zeros() as usize;
                return (at < hi).then_some(at);
            }
            i = (w + 1) * 64;
        }
        None
    }

    /// The first `n` free slots in a row that lie wholly in `lo..hi`.
    pub(crate) fn find_run(&self, lo: usize, hi: usize, n: usize) -> Option<usize> {
        if n == 0 {
            return None;
        }
        let hi = hi.min(self.len);
        let mut at = lo;
        while at + n <= hi {
            at = self.next(at, hi, false)?;
            if at + n > hi {
                return None;
            }
            match self.next(at, at + n, true) {
                None => return Some(at),
                Some(t) => at = t + 1,
            }
        }
        None
    }
}

/// Bits `lo..hi` of a word (`hi` up to 64).
fn mask(lo: usize, hi: usize) -> u64 {
    let upper = if hi >= 64 { u64::MAX } else { (1u64 << hi) - 1 };
    upper & !((1u64 << lo) - 1)
}

#[cfg(test)]
mod tests {
    use super::Bits;

    /// The search the `Vec<bool>` made, for comparison.
    fn slow(v: &[bool], lo: usize, hi: usize, n: usize) -> Option<usize> {
        let mut run = 0;
        for at in lo..hi.min(v.len()) {
            run = if v[at] { 0 } else { run + 1 };
            if run == n {
                return Some(at + 1 - n);
            }
        }
        None
    }

    #[test]
    fn matches_the_slow_search() {
        let len = 1000;
        let mut v = vec![false; len];
        let mut b = Bits::new(len);
        let mut seed: u64 = 0x9e37_79b9_7f4a_7c15;
        let mut rand = move || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };
        for _ in 0..20_000 {
            let a = (rand() % len as u64) as usize;
            let c = a + (rand() % 70) as usize;
            let taken = rand() % 2 == 0;
            b.set_range(a, c, taken);
            v[a..c.min(len)].fill(taken);
            let lo = (rand() % len as u64) as usize;
            let hi = lo + (rand() % 400) as usize;
            let n = 1 + (rand() % 90) as usize;
            assert_eq!(
                b.find_run(lo, hi, n),
                slow(&v, lo, hi, n),
                "lo {lo} hi {hi} n {n}"
            );
            assert_eq!(
                b.count_taken(lo, hi),
                v[lo..hi.min(len)].iter().filter(|t| **t).count()
            );
            assert_eq!(b.get(a), v.get(a).copied());
        }
    }
}
