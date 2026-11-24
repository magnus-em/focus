import Foundation

public enum PrepCatalog {
    public static var builtInNonLC: [PrepItem] {
        quantClassics + stat110HighYield + mlCoding + mlTheory + practicalSWE
    }

    public static var stat110HighYield: [PrepItem] {
        Stat110Catalog.all
            .flatMap(\.problems)
            .filter { $0.quantRelevance >= 4 && !$0.body.isEmpty && (!$0.answer.isEmpty || !$0.solutionSteps.isEmpty || !$0.firstLineHint.isEmpty) }
            .map { p in
                let hints = p.solutionSteps.isEmpty
                    ? (p.firstLineHint.isEmpty ? [] : [p.firstLineHint])
                    : p.solutionSteps.map { $0.title.isEmpty ? $0.body : "**\($0.title):** \($0.body)" }
                let diff: ProblemDifficulty = p.kind == .strategicPractice ? .easy : .medium
                let topic = mapStat110Topic(p.topic ?? p.title)
                let answerText = !p.answer.isEmpty ? p.answer : (p.solutionSteps.last?.body ?? p.firstLineHint)
                return PrepItem(
                    id: "stat110:\(p.id)",
                    track: .quant,
                    format: .probability,
                    title: p.title,
                    topic: topic,
                    difficulty: diff,
                    targetMinutes: diff == .easy ? 15 : 20,
                    frequency: p.quantRelevance,
                    prompt: p.body,
                    hints: hints,
                    answer: answerText,
                    sourceLabel: "Stat 110 HW\(p.setNumber) #\(p.number)"
                )
            }
    }

    private static func mapStat110Topic(_ raw: String) -> String {
        let s = raw.lowercased()
        if s.contains("markov") { return "Markov Chains" }
        if s.contains("martingale") { return "Martingales" }
        if s.contains("expect") || s.contains("indicator") || s.contains("linearity") { return "Expected Value" }
        if s.contains("combin") || s.contains("count") || s.contains("binomial") { return "Combinatorics" }
        if s.contains("normal") || s.contains("poisson") || s.contains("exponential") || s.contains("beta") || s.contains("gamma") || s.contains("dist") { return "Distributions" }
        if s.contains("walk") || s.contains("ruin") { return "Random Walks" }
        if s.contains("bayes") || s.contains("condit") { return "Probability" }
        return "Probability"
    }

    // MARK: - Quant Classics (Jane Street / Citadel / HRT / Two Sigma / Optiver)

    public static let quantClassics: [PrepItem] = [
        PrepItem(
            id: "quant:ev-hth-vs-htt",
            track: .quant, format: .probability,
            title: "Expected Flips to HTH vs HTT",
            topic: "Markov Chains", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "You flip a fair coin repeatedly. What is the expected number of flips until you first see `HTH`? What about `HTT`? Explain intuitively why they differ.",
            hints: [
                "Set up states by the longest prefix of the target currently matched (0, 1, 2, 3) and write first-step expectation equations.",
                "For `HTH`, failing on the third flip (getting T) drops you back to state 0, whereas for `HTT`, failing on the third flip (getting H) keeps you at state 1 (`H`)!",
                "Martingale shortcut: bet $1 on the sequence at each step with fair doubling; at the stopping time, sum the payouts of all active overlapping bets."
            ],
            answer: "`HTH` takes $E = 10$ flips; `HTT` takes $E = 8$ flips.\n\nBy the fair-betting martingale: when `HTH` ends, both the 3-step bet ($2^3 = 8$) and the 1-step `H` bet ($2^1 = 2$) win, so $E = 8 + 2 = 10$. When `HTT` ends, only the 3-step bet wins (no suffix is a prefix), so $E = 8$.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:dice-reroll-game",
            track: .quant, format: .probability,
            title: "Optimal Stopping: 3-Roll Die Game",
            topic: "Expected Value", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "You roll a fair 6-sided die up to 3 times. After each roll you may either stop and receive the face value in dollars, or forfeit it and roll again. What is the fair value of this game, and what is your optimal strategy?",
            hints: [
                "Work backward from the last roll (dynamic programming / backward induction).",
                "With 1 roll left, $V_1 = E[X] = 3.5$. With 2 rolls left, stop iff the roll beats $V_1$.",
                "Compute $V_2 = E[\\max(X, 3.5)]$, then $V_3 = E[\\max(X, V_2)]$."
            ],
            answer: "$V_1 = 3.5$.\n\n$V_2 = \\frac{1}{6}(4 + 5 + 6) + \\frac{3}{6}(3.5) = 2.5 + 1.75 = 4.25$.\n\n$V_3 = \\frac{1}{6}(5 + 6) + \\frac{4}{6}(4.25) = \\frac{11}{6} + \\frac{17}{6} = \\frac{28}{6} = \\frac{14}{3} \\approx \\$4.67$.\n\nStrategy: on roll 1 stop on $\\{5, 6\\}$; on roll 2 stop on $\\{4, 5, 6\\}$.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:gamblers-ruin-time",
            track: .quant, format: .probability,
            title: "Gambler's Ruin: Absorption Probability & Expected Time",
            topic: "Martingales", difficulty: .medium, targetMinutes: 20, frequency: 5,
            prompt: "A symmetric simple random walk $S_n$ starts at $0$ with steps $\\pm 1$ (prob $1/2$ each) and stops at $\\tau = \\inf\\{n : S_n = a \\text{ or } S_n = -b\\}$ for integers $a, b > 0$. Find $P(S_\\tau = a)$ and $E[\\tau]$.",
            hints: [
                "$S_n$ is a martingale and $\\tau$ has bounded $S_{n \\wedge \\tau}$, so apply Optional Stopping Theorem to $S_n$.",
                "For $E[\\tau]$, consider the quadratic martingale $M_n = S_n^2 - n$.",
                "Apply OST to $M_n$: $E[S_\\tau^2] - E[\\tau] = 0$."
            ],
            answer: "$P(S_\\tau = a) = \\frac{b}{a+b}$ and $P(S_\\tau = -b) = \\frac{a}{a+b}$.\n\nFrom $M_n = S_n^2 - n$: $$E[\\tau] = E[S_\\tau^2] = a^2 \\frac{b}{a+b} + b^2 \\frac{a}{a+b} = ab.$$",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:broken-stick-triangle",
            track: .quant, format: .probability,
            title: "Broken Stick Triangle Probability",
            topic: "Probability", difficulty: .easy, targetMinutes: 12, frequency: 5,
            prompt: "A stick of length $1$ is broken at two independent $\\text{Uniform}(0,1)$ points. What is the probability the three resulting pieces can form a triangle? Follow-up: what if you break the stick once at $U \\sim \\text{Uniform}(0,1)$, then break the *longer* piece uniformly at random?",
            hints: [
                "Three lengths summing to $1$ form a triangle iff every piece has length $< 1/2$.",
                "Draw the unit square $(X, Y) \\in [0,1]^2$: for $X < Y$, the conditions are $X < 1/2$, $Y > 1/2$, and $Y - X < 1/2$.",
                "For the follow-up, by symmetry assume $U > 1/2$ (prob 1); the second cut $V \\sim \\text{Uniform}(0, U)$ must satisfy $V < 1/2$ and $U - V < 1/2$."
            ],
            answer: "**Two independent cuts:** $P = 1/4$ (two right triangles of area $1/8$ each in the unit square).\n\n**Break the longer piece:** Given $U \\in (1/2, 1)$, valid second cuts lie in $(U - 1/2, 1/2)$ of length $1 - U$, so conditional prob is $\\frac{1-U}{U}$. Integrating over $U \\in (1/2, 1)$ with density $2$: $$2 \\int_{1/2}^1 \\frac{1-u}{u}\\,du = 2\\ln 2 - 1 \\approx 0.386.$$",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:coupon-collector-variance",
            track: .quant, format: .probability,
            title: "Coupon Collector: Expected Draws & Generalization",
            topic: "Expected Value", difficulty: .easy, targetMinutes: 15, frequency: 5,
            prompt: "There are $n$ distinct coupon types; each draw is uniform with replacement. Find the expected number of draws to collect all $n$ types. Follow-up: what is the expected number of *distinct* types seen after $k$ draws?",
            hints: [
                "Split the waiting time into independent geometric stages $T = T_1 + T_2 + \\dots + T_n$, where $T_i \\sim \\text{Geom}\\left(\\frac{n - i + 1}{n}\\right)$.",
                "For the follow-up, use indicator random variables $I_j = \\mathbf{1}\\{\\text{type } j \\text{ seen in } k \\text{ draws}\\}$ and linearity of expectation."
            ],
            answer: "Full collection: $$E[T] = n H_n = n\\sum_{i=1}^n \\frac{1}{i} \\approx n(\\ln n + \\gamma).$$\n\nDistinct types after $k$ draws: $$E[D_k] = n\\left(1 - \\left(1 - \\frac{1}{n}\\right)^k\\right).$$",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:cube-ant-hitting-time",
            track: .quant, format: .probability,
            title: "Random Walk on a Cube: Opposite Vertex Hitting Time",
            topic: "Markov Chains", difficulty: .medium, targetMinutes: 20, frequency: 5,
            prompt: "An ant starts at vertex $(0,0,0)$ of a unit cube and walks uniformly to an adjacent vertex each step. What is the expected number of steps to reach the opposite corner $(1,1,1)$? Follow-up: expected return time to $(0,0,0)$?",
            hints: [
                "Collapse the 8 vertices by Hamming distance $d \\in \\{0, 1, 2, 3\\}$ from $(0,0,0)$.",
                "Write $h_0 = 1 + h_1$, $h_1 = 1 + \\frac{1}{3}h_0 + \\frac{2}{3}h_2$, $h_2 = 1 + \\frac{2}{3}h_1 + \\frac{1}{3}h_3$ with $h_3 = 0$.",
                "For return time, use stationary distribution $\\pi_v = \\frac{\\deg(v)}{2|E|}$ and $E[T_{v \\to v}^+] = 1/\\pi_v$."
            ],
            answer: "Solving the 3-state system gives $h_2 = 7$, $h_1 = 9$, and **$h_0 = 10$ steps** to reach $(1,1,1)$.\n\nExpected return time to $(0,0,0)$ is $1/\\pi_0 = 8$ steps (all 8 vertices have degree 3, so $\\pi$ is uniform $1/8$).",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:order-stats-uniform",
            track: .quant, format: .probability,
            title: "Order Statistics of Uniforms & Expected Max/Min",
            topic: "Distributions", difficulty: .easy, targetMinutes: 15, frequency: 5,
            prompt: "Let $U_1, \\dots, U_n \\stackrel{\\text{i.i.d.}}{\\sim} \\text{Uniform}(0,1)$ with order statistics $U_{(1)} < \\dots < U_{(n)}$. Find $E[U_{(k)}]$, the distribution of $U_{(k)}$, and $E[U_{(n)} - U_{(1)}]$ using a symmetry argument (no heavy integration).",
            hints: [
                "Drop $n+1$ points uniformly on a circle of circumference $1$; cut the circle at point $n+1$.",
                "By rotational symmetry, the $n+1$ gaps have identical expected length $\\frac{1}{n+1}$.",
                "$U_{(k)}$ is the sum of the first $k$ gaps, and $U_{(k)} \\sim \\text{Beta}(k, n - k + 1)$."
            ],
            answer: "$$U_{(k)} \\sim \\text{Beta}(k, n - k + 1), \\qquad E[U_{(k)}] = \\frac{k}{n+1}.$$\n\nExpected range: $E[U_{(n)} - U_{(1)}] = \\frac{n - 1}{n + 1}$.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:airplane-seat",
            track: .quant, format: .probability,
            title: "100 Passengers & The Lost Boarding Pass",
            topic: "Probability", difficulty: .easy, targetMinutes: 12, frequency: 5,
            prompt: "100 passengers board a 100-seat plane. Passenger 1 sits in a uniformly random seat. Each subsequent passenger takes their assigned seat if free, otherwise picks uniformly among remaining free seats. What is the probability passenger 100 gets their own seat? Follow-up: what is the probability passenger $k$ gets their own seat?",
            hints: [
                "Only seats 1 and 100 ever decide passenger 100's fate — every time someone is displaced, they choose uniformly, so seat 1 and seat 100 are equally likely to be taken first.",
                "For passenger $k$, ignore seats $k+1, \\dots, 100$: passenger $k$ gets seat $k$ iff seat $1$ is chosen before seat $k$ among the $102 - k$ seats $\\{1, k, k+1, \\dots, 100\\}$... wait: look at the $(100 - k + 2)$ seats not yet claimed when someone reaches $k$."
            ],
            answer: "Passenger 100: **$P = 1/2$**.\n\nPassenger $k$ ($k \\ge 2$): among the $102 - k$ seats $\\{1, k, k+1, \\dots, 100\\}$, seat $k$ is the only one that displaces $k$; every choice among them is symmetric until seat $1$ or $k$ is picked, wait — seat $1$ ends displacement while $k+1\\dots 100$ continue it, so seat $k$ is taken before seat $1$ with probability $\\frac{1}{102 - k}$, hence $$P(\\text{passenger } k \\text{ gets own seat}) = \\frac{101 - k}{102 - k}.$$",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:red-black-cards",
            track: .quant, format: .probability,
            title: "Card Flip Betting: Stopping on Red vs Black",
            topic: "Martingales", difficulty: .medium, targetMinutes: 20, frequency: 5,
            prompt: "A standard deck of 26 red and 26 black cards is dealt one by one. You may stop at any time and win $1 for each red card remaining minus $1 for each black card remaining (equivalently, bet $1 that the next card is red). Wait: first, what is the probability the *next* card is red under any stopping rule? Second, what if you get +$1 per red dealt so far and -$1 per black dealt so far and can stop at any time (with 0 floor)?",
            hints: [
                "For the single next card: let $M_n$ be the fraction of red cards remaining after $n$ cards. Check if $M_n$ is a martingale!",
                "If you stop at stopping time $\\tau$, your probability of winning on the next card is $E[M_\\tau] = M_0 = 1/2$ — no strategy beats 50%!",
                "For the cumulative $+1/-1$ payoff with optional stopping, you have a free option: solve backward on $(r, b)$ with $V(r, b) = \\max\\left(0, \\frac{r}{r+b}(1 + V(r-1,b)) + \\frac{b}{r+b}(-1 + V(r,b-1))\\right)$."
            ],
            answer: "1. **Next card is red:** $E[M_\\tau] = 1/2$ for *every* stopping rule (by Optional Stopping Theorem on the bounded martingale $M_n = R_n / (R_n + B_n)$).\n2. **Cumulative payoff with optional stopping:** positive value! E.g. for 2R, 2B: $V(2,2) = 2/3$; for 26R, 26B: $V \\approx \\$2.62$ (value of the timing option).",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:kelly-criterion",
            track: .quant, format: .probability,
            title: "Kelly Criterion & Optimal Bet Sizing",
            topic: "Options Math", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "You can repeatedly bet any fraction $f \\in [0, 1]$ of your bankroll on a biased coin with win probability $p > 1/2$ paying even money ($+f$ on win, $-f$ on loss). Derive the fraction $f^*$ that maximizes long-run exponential growth rate. What happens if you bet $2f^*$?",
            hints: [
                "After $N$ bets with $W$ wins, wealth is $X_N = X_0 (1+f)^W (1-f)^{N-W}$. Maximize $g(f) = E[\\ln(X_1 / X_0)]$.",
                "Differentiate $g(f) = p\\ln(1+f) + (1-p)\\ln(1-f)$ with respect to $f$ and set to 0.",
                "For asymmetric odds paying $b:1$, $g(f) = p\\ln(1+bf) + q\\ln(1-f)$."
            ],
            answer: "Setting $g'(f) = \\frac{p}{1+f} - \\frac{1-p}{1-f} = 0$ gives **$f^* = 2p - 1$** (general odds $b:1$: $f^* = \\frac{bp - q}{b}$).\n\nBetting $2f^*$ (double Kelly) yields approximately **zero** log-growth ($g(2f^*) \\approx 0$) with huge variance; exceeding $2f^*$ causes almost-sure ruin. Fractional Kelly (e.g. half-Kelly) gets 75% of the growth rate with 25% of the variance.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:market-making-dice",
            track: .quant, format: .probability,
            title: "Making a Market on the Sum of 3 Dice (with Asymmetric Info)",
            topic: "Market Making", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "You make a two-sided market on $S = D_1 + D_2 + D_3$ (three fair 6-sided dice). First, quote a fair market with 1-point spread. Now suppose the counterparty peeks at $D_1$ before deciding whether to lift your offer or hit your bid (size 1). What is your new break-even spread if you must quote symmetric around $10.5$?",
            hints: [
                "Uninformed fair value is $E[S] = 3 \\times 3.5 = 10.5$.",
                "If you quote $[10.5 - h, 10.5 + h]$, the informed trader buys iff $E[S \\mid D_1] = D_1 + 7 > 10.5 + h$, i.e. $D_1 > 3.5 + h$.",
                "Check each half-spread $h$: if $h < 2.5$, when $D_1 = 6$, $E[S \\mid D_1 = 6] = 13$, so the trader ALWAYS buys and has positive EV unless your offer is $\\ge 13$!"
            ],
            answer: "Against a **100% informed** trader who only trades when they have edge, **no finite spread under $h = 2.5$ ($[8, 13]$) breaks even** — adverse selection guarantees negative EV whenever $10.5 + h < 13$!\n\nAt $[8, 13]$, even knowing $D_1 = 6$ ($E = 13$) or $D_1 = 1$ ($E = 8$) yields zero edge. With a mix of uninformed flow (prob $1-q$) and informed flow (prob $q$), set spread so uninformed spread revenue offsets adverse selection loss.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:correlation-psd-bounds",
            track: .quant, format: .probability,
            title: "Correlation Matrix PSD Bounds",
            topic: "Linear Algebra", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "Random variables $X, Y, Z$ satisfy $\\text{Corr}(X, Y) = 0.8$ and $\\text{Corr}(Y, Z) = 0.8$. What is the exact allowable range for $\\rho = \\text{Corr}(X, Z)$? Follow-up: for $n$ equicorrelated variables with pairwise correlation $\\rho$, what is the minimum possible $\\rho$?",
            hints: [
                "A valid correlation matrix $\\Sigma$ must be positive semidefinite ($\\det(\\Sigma) \\ge 0$).",
                "Geometrically, standardized variables are unit vectors on the sphere: $\\cos \\theta_{XY} = 0.8$, $\\cos \\theta_{YZ} = 0.8$, so $\\theta_{XZ} \\in [|\\theta_{XY} - \\theta_{YZ}|, \\theta_{XY} + \\theta_{YZ}]$.",
                "For equicorrelated $\\Sigma = (1-\\rho)I + \\rho \\mathbf{1}\\mathbf{1}^T$, find the smallest eigenvalue."
            ],
            answer: "Using $\\cos(\\theta_1 \\pm \\theta_2) = \\rho_{12}\\rho_{23} \\mp \\sqrt{(1-\\rho_{12}^2)(1-\\rho_{23}^2)}$: $$0.64 - 0.36 \\le \\rho \\le 0.64 + 0.36 \\implies \\rho \\in [0.28, 1.0].$$\n\nFor $n$ equicorrelated variables, eigenvalues are $1-\\rho$ (mult. $n-1$) and $1 + (n-1)\\rho$, requiring **$\\rho \\ge -\\frac{1}{n-1}$**.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:pirate-gold",
            track: .quant, format: .probability,
            title: "5 Pirates & 100 Gold Coins",
            topic: "Game Theory", difficulty: .easy, targetMinutes: 12, frequency: 4,
            prompt: "5 perfectly rational pirates (ranked 1 most senior to 5 most junior) split 100 gold coins. The most senior surviving pirate proposes a split; all surviving pirates vote (including the proposer). If $\\ge 50\\%$ approve, it passes; otherwise the proposer is thrown overboard and the next pirate proposes. Pirates prefer survival > more gold > throwing others overboard. What does Pirate 1 propose?",
            hints: [
                "Solve by backward induction starting with $N = 2$ pirates (4 and 5).",
                "With 2 pirates, Pirate 4 proposes $(100, 0)$ and wins 1–1 (50%).",
                "Build up $N = 3, 4, 5$: each proposer only needs to bribe the cheapest votes with 1 coin more than what they'd get in the $N-1$ subgame."
            ],
            answer: "Backward induction:\n- 2 pirates (4,5): `(100, 0)`\n- 3 pirates (3,4,5): `(99, 0, 1)`\n- 4 pirates (2,3,4,5): `(99, 0, 1, 0)`\n- **5 pirates (1,2,3,4,5): `(98, 0, 1, 0, 1)`** (Pirate 1 buys Pirates 3 and 5 for 1 coin each).",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:uniform-sum-exceed-one",
            track: .quant, format: .probability,
            title: "Expected Uniforms Until Sum Exceeds 1",
            topic: "Distributions", difficulty: .medium, targetMinutes: 20, frequency: 5,
            prompt: "Let $U_1, U_2, \\dots \\stackrel{\\text{i.i.d.}}{\\sim} \\text{Uniform}(0,1)$, and $N = \\inf\\{n : U_1 + \\dots + U_n > 1\\}$. Find $E[N]$.",
            hints: [
                "Use the tail-sum formula $E[N] = \\sum_{k=0}^\\infty P(N > k) = \\sum_{k=0}^\\infty P(U_1 + \\dots + U_k \\le 1)$.",
                "What is the volume of the $k$-dimensional simplex $\\{u_i \\ge 0 : u_1 + \\dots + u_k \\le 1\\}$?",
                "Alternatively, let $f(x) = E[N_x]$ for threshold $x \\in [0, 1]$ and write the integral equation $f(x) = 1 + \\int_0^x f(t)\\,dt$."
            ],
            answer: "$P(U_1 + \\dots + U_k \\le 1) = \\frac{1}{k!}$ (volume of the standard $k$-simplex), so $$E[N] = \\sum_{k=0}^\\infty \\frac{1}{k!} = e \\approx 2.71828.$$",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:bayesian-biased-coin",
            track: .quant, format: .probability,
            title: "Beta-Binomial Updating & Laplace's Rule of Succession",
            topic: "Statistics", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "You pick a coin whose heads probability $p \\sim \\text{Uniform}(0, 1)$. You flip it $n$ times and observe $k$ heads. What is the posterior distribution of $p$, and what is the probability the $(n+1)$-th flip is heads?",
            hints: [
                "$\\text{Uniform}(0,1)$ is $\\text{Beta}(1, 1)$, which is conjugate to the Binomial likelihood $p^k(1-p)^{n-k}$.",
                "Posterior is $\\text{Beta}(\\alpha + k, \\beta + n - k)$.",
                "By Law of Total Probability, $P(H_{n+1} \\mid \\text{data}) = E[p \\mid \\text{data}]$."
            ],
            answer: "Posterior: $p \\mid (k \\text{ heads in } n) \\sim \\text{Beta}(k+1, n-k+1)$.\n\nPredictive probability of heads on flip $n+1$: $$E[p \\mid \\text{data}] = \\frac{k + 1}{n + 2}.$$",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:ols-ridge-geometry",
            track: .quant, format: .probability,
            title: "OLS vs Ridge: Closed Form, Variance, and Collinearity",
            topic: "Linear Algebra", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "For linear model $y = X\\beta + \\varepsilon$ with $\\text{Cov}(\\varepsilon) = \\sigma^2 I$, write the OLS estimator $\\hat\\beta_{\\text{OLS}}$, its covariance matrix, and the Ridge estimator $\\hat\\beta_\\lambda$. Using the SVD $X = U\\Sigma V^T$, explain exactly how Ridge shrinks directions and why it reduces MSE under multicollinearity.",
            hints: [
                "Minimize $\\|y - X\\beta\\|_2^2 + \\lambda\\|\\beta\\|_2^2$; differentiate to get normal equations.",
                "Substitute $X = U\\Sigma V^T$ into $\\hat\\beta_\\lambda = (X^T X + \\lambda I)^{-1} X^T y$.",
                "Compare shrinkage factors $\\frac{\\sigma_i^2}{\\sigma_i^2 + \\lambda}$ for large vs small singular values $\\sigma_i$."
            ],
            answer: "$\\hat\\beta_{\\text{OLS}} = (X^T X)^{-1} X^T y$, $\\text{Cov}(\\hat\\beta_{\\text{OLS}}) = \\sigma^2 (X^T X)^{-1}$, $\\hat\\beta_\\lambda = (X^T X + \\lambda I)^{-1} X^T y$.\n\nIn SVD coordinates, Ridge scales the $i$-th principal component by $\\frac{\\sigma_i^2}{\\sigma_i^2 + \\lambda}$: high-variance directions ($\\sigma_i^2 \\gg \\lambda$) are barely shrunk, while collinear near-zero $\\sigma_i$ directions (where OLS variance $\\sigma^2 / \\sigma_i^2$ explodes) are heavily damped. By James-Stein / bias-variance trade-off, there always exists $\\lambda > 0$ with strictly lower MSE than OLS.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:ant-stick-collision",
            track: .quant, format: .probability,
            title: "Ants on a Meter Stick",
            topic: "Brainteasers", difficulty: .easy, targetMinutes: 10, frequency: 4,
            prompt: "100 ants are placed at arbitrary positions on a 1-meter stick, each facing left or right. All ants walk at 1 m/min. Whenever two ants collide, they both instantly reverse direction. What is the maximum time until all ants have fallen off? Follow-up: if positions are $\\text{i.i.d. Uniform}(0,1)$ and directions fair, what is the expected time until the *last* ant falls off?",
            hints: [
                "Ignore ant identities: two ants colliding and reversing is identical to two ants passing straight through each other!",
                "Each ant's distance to exit is independently $\\text{Uniform}(0,1)$ (whether facing left or right!).",
                "The last exit time is the maximum of $n = 100$ i.i.d. $\\text{Uniform}(0,1)$ random variables."
            ],
            answer: "**Worst case:** 1 minute.\n\n**Expected last-ant time:** since each ant's exit time is $\\text{Uniform}(0,1)$ independently, $$E[\\max(U_1, \\dots, U_{100})] = \\frac{100}{101} \\text{ min}.$$",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:second-price-first-price-auction",
            track: .quant, format: .probability,
            title: "First-Price Sealed-Bid Auction Equilibrium",
            topic: "Game Theory", difficulty: .hard, targetMinutes: 20, frequency: 4,
            prompt: "$n$ risk-neutral bidders have private values $V_1, \\dots, V_n \\stackrel{\\text{i.i.d.}}{\\sim} \\text{Uniform}(0, 1)$ in a first-price sealed-bid auction. Derive the symmetric Bayes-Nash equilibrium bidding strategy $b(v)$ and compare the seller's expected revenue to a second-price auction.",
            hints: [
                "Guess linear $b(v) = c v$. If everyone else plays $c v$, bidding $x$ wins iff $\\max_{j \\neq i} V_j < x / c$.",
                "Maximize expected profit $(v - x)\\left(\\frac{x}{c}\\right)^{n-1}$ over $x$, then set $x^* = c v$.",
                "Compare $E[b(V_{(n)})]$ with $E[V_{(n-1)}]$ (Revenue Equivalence Theorem)."
            ],
            answer: "Maximizing $(v - x) x^{n-1}$ gives $x^* = \\frac{n-1}{n} v$, so the symmetric equilibrium is **$b(v) = \\frac{n-1}{n} v$** (shade your bid by $1/n$).\n\nExpected seller revenue is $\\frac{n-1}{n} E[V_{(n)}] = \\frac{n-1}{n} \\cdot \\frac{n}{n+1} = \\frac{n-1}{n+1} = E[V_{(n-1)}]$ — identical to the second-price auction (Revenue Equivalence).",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:random-walk-reflection",
            track: .quant, format: .probability,
            title: "Ballot Theorem & Reflection Principle",
            topic: "Random Walks", difficulty: .hard, targetMinutes: 25, frequency: 4,
            prompt: "In an election, candidate A receives $a$ votes and candidate B receives $b$ votes, with $a > b$. Votes are counted in uniformly random order. Prove the probability that A stays strictly ahead of B throughout the entire count is $\\frac{a-b}{a+b}$.",
            hints: [
                "Total paths from $(0,0)$ to $(a+b, a-b)$ is $\\binom{a+b}{a}$. A valid path must start with a vote for A (going to $(1, 1)$) and never touch $y = 0$.",
                "Count bad paths from $(1, 1)$ to $(a+b, a-b)$ that touch $y = 0$: reflect the prefix up to the first hit of $y = 0$ across the x-axis.",
                "Reflected paths are in 1-to-1 bijection with ALL paths from $(1, -1)$ to $(a+b, a-b)$."
            ],
            answer: "Paths starting with A: $\\binom{a+b-1}{a-1}$. Bad paths touching $0$ biject via reflection with paths from $(1, -1)$ to $(a+b, a-b)$, which require $a$ up-steps out of $a+b-1$: $\\binom{a+b-1}{a}$.\n\n$$P = \\frac{\\binom{a+b-1}{a-1} - \\binom{a+b-1}{a}}{\\binom{a+b}{a}} = \\frac{a - b}{a + b}.$$",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:black-scholes-put-call",
            track: .quant, format: .probability,
            title: "Put-Call Parity, Delta Intuition & ATM Option Approximation",
            topic: "Options Math", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "1. State and prove Put-Call Parity for European options (no dividends). 2. For an ATM European call ($S = K$, $r = 0$, vol $\\sigma$, time $T$), derive the quick trading-floor approximation $C \\approx 0.4 \\cdot S \\sigma \\sqrt{T}$. 3. Why is ATM call Delta slightly *above* $0.5$?",
            hints: [
                "For #1, compare portfolios $C + K e^{-rT}$ and $P + S$ at expiry $T$: both equal $\\max(S_T, K)$.",
                "For #2, $d_1 = \\frac{1}{2}\\sigma\\sqrt{T}$, $d_2 = -\\frac{1}{2}\\sigma\\sqrt{T}$; Taylor-expand $\\Phi(x) \\approx \\frac{1}{2} + \\frac{x}{\\sqrt{2\\pi}}$ around $0$.",
                "For #3, $\\Delta = \\Phi(d_1)$ where $d_1 = \\frac{1}{2}\\sigma\\sqrt{T} > 0$ (even at $r=0$, lognormal right-skew shifts the probability-weighted payoff)."
            ],
            answer: "1. **$C - P = S - K e^{-rT}$** (by no-arbitrage replication of $\\max(S_T, K)$).\n2. $C = S(\\Phi(d_1) - \\Phi(-d_1)) \\approx S \\cdot 2 \\cdot \\frac{\\frac{1}{2}\\sigma\\sqrt{T}}{\\sqrt{2\\pi}} = \\frac{S\\sigma\\sqrt{T}}{\\sqrt{2\\pi}} \\approx 0.3989\\, S\\sigma\\sqrt{T}$.\n3. $\\Delta = \\Phi\\left(\\frac{1}{2}\\sigma\\sqrt{T}\\right) > 0.5$ because $S_T$ is lognormal (convexity / right-skew makes up-moves larger in dollars than down-moves; under the stock measure $S$, drift is $+\\frac{1}{2}\\sigma^2$).",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:secretary-problem",
            track: .quant, format: .probability,
            title: "Secretary Problem: Optimal 1/e Stopping Rule",
            topic: "Probability", difficulty: .hard, targetMinutes: 20, frequency: 4,
            prompt: "You interview $n$ candidates sequentially in random order and must accept or reject immediately after each interview, aiming to maximize the probability of picking the single best candidate. Derive the optimal reject-first-$r$ cutoff as $n \\to \\infty$ and the resulting win probability.",
            hints: [
                "Fix cutoff $r$: reject the first $r$, then hire the first candidate better than all prior ones.",
                "You win on candidate $k > r$ iff candidate $k$ is the overall best (prob $1/n$) AND the best among the first $k-1$ appeared in the first $r$ (prob $r / (k-1)$).",
                "Sum $P(r) = \\frac{r}{n}\\sum_{k=r+1}^n \\frac{1}{k-1} \\approx -x \\ln x$ where $x = r/n$."
            ],
            answer: "Maximizing $f(x) = -x \\ln x$ gives $f'(x) = -\\ln x - 1 = 0 \\implies x^* = 1/e \\approx 0.368$.\n\nSkip the first $n/e$ candidates, then hire the next record-breaker. Win probability converges to **$1/e \\approx 36.8\\%$**.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:random-permutation-cycles",
            track: .quant, format: .probability,
            title: "100 Prisoners Box Problem & Expected Cycles",
            topic: "Combinatorics", difficulty: .medium, targetMinutes: 15, frequency: 4,
            prompt: "100 prisoners each inspect up to 50 of 100 boxes containing a random permutation of numbers $1\\dots 100$, trying to find their own number. Using the cycle-following strategy, prove the probability *all* 100 succeed is $> 30\\%$. Follow-up: what is the expected number of cycles in a uniform permutation of length $n$?",
            hints: [
                "Everyone succeeds iff the permutation has NO cycle of length $L > 50$.",
                "Since at most one cycle can have length $> 50$, the events $\\{\\text{exists cycle of length } L\\}$ for $L = 51\\dots 100$ are mutually exclusive!",
                "Count permutations containing a specific length-$L$ cycle: $\\binom{n}{L}(L-1)!(n-L)! = n!/L$, so $P(\\text{cycle of length } L) = 1/L$."
            ],
            answer: "$$P(\\text{fail}) = \\sum_{L=51}^{100} \\frac{1}{L} \\approx \\ln 2 \\approx 0.693 \\implies P(\\text{all win}) \\approx 1 - \\ln 2 \\approx 31.2\\%.$$\n\nExpected number of cycles: each element in a cycle of length $k$ contributes $1/k$, or build inductively (element $i$ closes a new cycle with prob $1/i$) giving **$E[\\text{cycles}] = H_n \\approx \\ln n + \\gamma$**.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:ito-lemma-gbm",
            track: .quant, format: .probability,
            title: "Itô's Lemma & Geometric Brownian Motion Drift Correction",
            topic: "Stochastic Calculus", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "Suppose stock price $S_t$ follows Geometric Brownian Motion: $dS_t = \\mu S_t \\,dt + \\sigma S_t \\,dW_t$.\n\n1. Apply Itô's Lemma to $f(S_t) = \\ln S_t$ to solve for $S_t$ explicitly.\n2. Why is the median growth rate $\\mu - \\frac{1}{2}\\sigma^2$ strictly lower than the expected return $\\mu$?\n3. What is $E[S_t^2]$?",
            hints: [
                "Itô's Lemma: $df = f'(S) dS + \\frac{1}{2} f''(S) (dS)^2$, with $(dW_t)^2 = dt$.",
                "Here $f'(S) = 1/S$ and $f''(S) = -1/S^2$, giving the famous $-\\frac{1}{2}\\sigma^2 dt$ volatility drag term!",
                "For $E[S_t^2]$, use the MGF of Normal: $E[e^{2X}] = e^{2\\mu_X + 2\\sigma_X^2}$."
            ],
            answer: "1. $d(\\ln S_t) = (\\mu - \\frac{1}{2}\\sigma^2)\\,dt + \\sigma\\,dW_t \\implies \\mathbf{S_t = S_0 \\exp\\big((\\mu - \\frac{1}{2}\\sigma^2)t + \\sigma W_t\\big)}$.\n2. Volatility drag (Jensen's inequality on concave $\\ln$): $+50\\%$ then $-50\\%$ leaves $0.75 < 1$.\n3. $E[S_t^2] = S_0^2 e^{(2\\mu + \\sigma^2)t}$.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:adverse-selection-bid-ask",
            track: .quant, format: .probability,
            title: "Glosten-Milgrom Market Making & Adverse Selection",
            topic: "Market Making", difficulty: .medium, targetMinutes: 20, frequency: 5,
            prompt: "An asset's true value is $V \\in \\{0, 100\\}$ with prior $P(V=100) = p$. A trader arrives: with prob $\\alpha$ they are **informed** (know $V$ and buy iff $V=100$, sell iff $V=0$), and with prob $1-\\alpha$ they are **uninformed** (buy or sell 50/50).\n\n1. What are the zero-profit competitive ask $A$ and bid $B$?\n2. What is the resulting bid-ask spread when $p = 1/2$?\n3. What happens to the quote after you get lifted at the ask?",
            hints: [
                "Zero-profit ask $A = E[V \\mid \\text{Buy}]$, bid $B = E[V \\mid \\text{Sell}]$ (regret-free quotes!).",
                "Use Bayes' rule: $P(\\text{Buy} \\mid V=100) = \\alpha + \\frac{1-\\alpha}{2} = \\frac{1+\\alpha}{2}$, while $P(\\text{Buy} \\mid V=0) = \\frac{1-\\alpha}{2}$.",
                "After a buy, your new prior $p'$ equals the old ask $A/100$ — the entire quote shifts upward!"
            ],
            answer: "1. $A = 100 \\cdot P(V=100 \\mid \\text{Buy}) = 100 \\cdot \\frac{p(1+\\alpha)}{p(1+\\alpha) + (1-p)(1-\\alpha)}$, and $B = 100 \\cdot \\frac{p(1-\\alpha)}{p(1-\\alpha) + (1-p)(1+\\alpha)}$.\n2. At $p = 1/2$: $A = 50(1+\\alpha)$, $B = 50(1-\\alpha)$, so **spread $= 100\\alpha$** (pure adverse selection cost, zero inventory cost!).\n3. After being lifted, posterior $p' = A/100$, so both bid and ask step upward to reflect the new information.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:optional-stopping-biased-walk",
            track: .quant, format: .probability,
            title: "Biased Gambler's Ruin & Exponential Martingale",
            topic: "Martingales", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "Start at $X_0 = k$ ($0 < k < N$) on a biased random walk ($+1$ with prob $p \\neq 1/2$, $-1$ with prob $q = 1-p$) with absorbing barriers at $0$ and $N$.\n\n1. Construct an exponential martingale $M_t = r^{X_t}$ and derive $P(X_\\tau = N)$.\n2. Find the expected hitting time $E[\\tau]$ using a second martingale.",
            hints: [
                "Solve $E[r^{X_{t+1}} \\mid \\mathcal{F}_t] = r^{X_t} \\implies p r + q r^{-1} = 1 \\implies r = q/p$.",
                "Check Optional Stopping conditions ($r^{X_t}$ is bounded on $[0, N]$!).",
                "For $E[\\tau]$: $Y_t = X_t - (p-q)t$ is a martingale!"
            ],
            answer: "1. $r = q/p$ gives $E[(q/p)^{X_\\tau}] = (q/p)^k \\implies \\mathbf{P(X_\\tau = N) = \\frac{1 - (q/p)^k}{1 - (q/p)^N}}$.\n2. Using $Y_t = X_t - (p-q)t$: $E[X_\\tau] - (p-q)E[\\tau] = k \\implies \\mathbf{E[\\tau] = \\frac{N \\cdot P(X_\\tau = N) - k}{p - q}}$.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:equicorrelation-eigenvalues",
            track: .quant, format: .probability,
            title: "Equicorrelation Matrix Eigenvalues & Minimum Correlation",
            topic: "Linear Algebra", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "Consider the $n \\times n$ equicorrelation matrix $\\Sigma$ with $1$s on the diagonal and $\\rho$ everywhere off-diagonal.\n\n1. Find ALL $n$ eigenvalues and eigenvectors of $\\Sigma$ without expanding a determinant.\n2. Deduce the exact range of $\\rho$ for which $\\Sigma$ is valid (positive semi-definite).\n3. Compute $\\det(\\Sigma)$ and $\\Sigma^{-1}$ in closed form.",
            hints: [
                "Write $\\Sigma = (1-\\rho)I + \\rho \\mathbf{1}\\mathbf{1}^\\top$ (rank-1 update of a scaled identity!).",
                "Vector $\\mathbf{1}$ has eigenvalue $1 + (n-1)\\rho$; any vector orthogonal to $\\mathbf{1}$ (multiplicity $n-1$) has eigenvalue $1 - \\rho$.",
                "Use Sherman-Morrison for $\\Sigma^{-1}$!"
            ],
            answer: "1. $\\Sigma = (1-\\rho)I + \\rho \\mathbf{1}\\mathbf{1}^\\top$: eigenvalues are **$1 + (n-1)\\rho$** (mult 1, eigenvector $\\mathbf{1}$) and **$1-\\rho$** (mult $n-1$, subspace $\\perp \\mathbf{1}$).\n2. PSD iff all eigenvalues $\\ge 0 \\iff \\mathbf{-\\frac{1}{n-1} \\le \\rho \\le 1}$.\n3. $\\det(\\Sigma) = (1-\\rho)^{n-1}(1+(n-1)\\rho)$; Sherman-Morrison gives $\\Sigma^{-1} = \\frac{1}{1-\\rho}\\big(I - \\frac{\\rho}{1+(n-1)\\rho}\\mathbf{1}\\mathbf{1}^\\top\\big)$.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:black-scholes-gamma-theta",
            track: .quant, format: .probability,
            title: "ATM Delta Intuition & Gamma-Theta Break-Even",
            topic: "Options Math", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "1. Why is an ATM European call's Delta slightly **greater** than $0.5$ even when $r = 0$, while its risk-neutral ITM probability $P(S_T > K)$ is slightly **less** than $0.5$?\n2. From the Black-Scholes PDE ($r=0$), derive the daily delta-hedged PnL formula and exact break-even move in terms of implied vol $\\sigma$.",
            hints: [
                "At $S=K, r=0$: $d_1 = +\\frac{1}{2}\\sigma\\sqrt{T}$ while $d_2 = -\\frac{1}{2}\\sigma\\sqrt{T}$!",
                "$\\Delta = \\Phi(d_1) > 0.5$ measures share-weighted sensitivity (convex lognormal upside), whereas $P(S_T > K) = \\Phi(d_2) < 0.5$.",
                "$\\text{PnL} \\approx \\Theta \\,dt + \\frac{1}{2}\\Gamma (\\Delta S)^2 = \\frac{1}{2}\\Gamma S^2\\big((\\Delta S/S)^2 - \\sigma^2 dt\\big)$."
            ],
            answer: "1. Lognormal right-skew: $\\Delta = \\Phi(+\\frac{1}{2}\\sigma\\sqrt{T}) > 0.5$ (more shares needed to hedge asymmetric upside) while $P(S_T > K) = \\Phi(-\\frac{1}{2}\\sigma\\sqrt{T}) < 0.5$.\n2. Since $\\Theta = -\\frac{1}{2}\\sigma^2 S^2 \\Gamma$, delta-hedged PnL $= \\frac{1}{2}\\Gamma S^2\\big((\\Delta S/S)^2 - \\sigma^2 dt\\big)$: long gamma breaks even when daily realized move $|\\Delta S/S| = \\sigma / \\sqrt{252}$ (roughly $\\sigma_{\\text{annual}} / 16$!).",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:unlimited-dice-cost",
            track: .quant, format: .probability,
            title: "Optimal Stopping: Unlimited Dice Rolls at $1 per Reroll",
            topic: "Expected Value", difficulty: .easy, targetMinutes: 12, frequency: 5,
            prompt: "You pay nothing for your first roll of a fair 6-sided die. After any roll, you may either stop and collect the face value in dollars, or pay \\$1 to roll again (forfeiting the previous value). What is the optimal stopping rule and fair value of the game?",
            hints: [
                "The game is stationary, so the optimal strategy is a threshold: stop iff roll $\\ge k$, with value $V$.",
                "You reroll iff current face $< V - 1$ (since rerolling costs \\$1 and yields $V$ in expectation).",
                "Test threshold $k=5$ (keep 5,6) and $k=4$ (keep 4,5,6) directly!"
            ],
            answer: "Keep $\\{5, 6\\}$: $V = \\frac{1}{3}(5.5) + \\frac{2}{3}(V - 1) \\implies \\frac{1}{3}V = \\frac{3.5}{3} \\implies V = 3.5$ (suboptimal!).\nKeep $\\{4, 5, 6\\}$: $V = \\frac{1}{2}(5) + \\frac{1}{2}(V - 1) \\implies \\frac{1}{2}V = 2 \\implies \\mathbf{V = 4}$ (and on a 4, stopping gives 4 while rerolling gives $V-1 = 3$, strictly worse; on a 3, rerolling gives $V-1 = 3$, indifferent!). Optimal value is **\\$4**.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:biased-coin-fair-sample",
            track: .quant, format: .probability,
            title: "Von Neumann Extractor & Optimal Fair Bit Generation",
            topic: "Probability", difficulty: .medium, targetMinutes: 15, frequency: 4,
            prompt: "You have a coin with unknown bias $p \\in (0,1)$.\n\n1. How do you simulate a fair coin flip, and what is the expected number of biased flips per fair bit?\n2. What is the Shannon entropy upper bound on fair bits extracted per biased flip, and how does Peres's method reach it?",
            hints: [
                "Flip in pairs: HT → 1, TH → 0, HH/TT → discard and repeat.",
                "Success prob per pair is $2p(1-p)$, so expected pairs $= \\frac{1}{2p(1-p)}$ and expected flips $= \\frac{1}{p(1-p)}$.",
                "Shannon bound: $H(p) = -p\\log_2 p - (1-p)\\log_2(1-p)$ fair bits per flip. Von Neumann wastes the information in HH vs TT!"
            ],
            answer: "1. Flip pairs: `HT -> 1`, `TH -> 0`, retry on `HH`/`TT`. Expected flips $= \\mathbf{\\frac{1}{p(1-p)}}$ (minimum 4 at $p=1/2$).\n2. Information-theoretic limit is **$H(p)$ fair bits/flip**. Peres's recursive extractor feeds the discarded `HH`/`TT` stream (another biased coin!) and pair-equality bits recursively back into the extractor, asymptotically achieving $H(p)$.",
            sourceLabel: "Quant Classic"
        ),
        PrepItem(
            id: "quant:n-cuts-polygon",
            track: .quant, format: .probability,
            title: "N Random Cuts on a Stick Forming an (N+1)-gon",
            topic: "Distributions", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "You make $n$ independent uniform cuts on a stick of length $1$, yielding $n+1$ pieces.\n\n1. What is the probability that the $n+1$ pieces can form a closed $(n+1)$-gon?\n2. What is the expected length of the **largest** piece?",
            hints: [
                "A closed $(n+1)$-gon forms iff NO piece exceeds $1/2$. At most ONE piece can exceed $1/2$, so those $n+1$ events are disjoint!",
                "The probability a specific piece exceeds $1/2$ equals the probability all $n$ cuts fall in the remaining half: $(1/2)^n$.",
                "Largest gap among $n+1$ Dirichlet$(1,\\dots,1)$ pieces: use exponential representation $E[\\max_i X_i / \\sum X_j] = \\frac{H_{n+1}}{n+1}$!"
            ],
            answer: "1. By mutual exclusivity of pieces $> 1/2$: $P(\\text{fail}) = (n+1)(1/2)^n$, so $P(\\text{valid } (n+1)\\text{-gon}) = \\mathbf{1 - \\frac{n+1}{2^n}}$ (for $n=2$ cuts → triangle: $1/4$).\n2. By memorylessness of exponentials (order stats of $n+1$ iid Exp$(1)$ normalized by their sum), $E[\\text{max piece}] = \\mathbf{\\frac{H_{n+1}}{n+1}}$.",
            sourceLabel: "Quant Classic"
        ),
    ]

    // MARK: - ML Coding from Scratch (PyTorch / NumPy)

    public static let mlCoding: [PrepItem] = [
        PrepItem(
            id: "ml:code-causal-mha",
            track: .ml, format: .mlCoding,
            title: "Causal Multi-Head Self-Attention (PyTorch)",
            topic: "Transformers & Attention", difficulty: .medium, targetMinutes: 25, frequency: 5,
            prompt: "Implement `CausalMultiHeadAttention(nn.Module)` from scratch in PyTorch without `F.scaled_dot_product_attention`.\n\nRequirements:\n- Single fused QKV projection or separate Q/K/V linear layers, output projection $W_O$.\n- Proper head reshape/transpose `(B, T, D) -> (B, H, T, d_h)` and merge back.\n- Scaling by $1/\\sqrt{d_h}$, upper-triangular causal mask using `-inf` (or `torch.finfo(x.dtype).min`) registered as a buffer, attention dropout.\n- Verify shapes and causality (changing token $t+1$ does not change output at $\\le t$).",
            hints: [
                "Use `.view(B, T, H, d_h).transpose(1, 2)` for `(B, H, T, d_h)` and `.transpose(1, 2).contiguous().view(B, T, D)` to recombine.",
                "Mask BEFORE softmax: `scores = scores.masked_fill(mask[:T, :T] == 0, float('-inf'))`.",
                "Be careful with `softmax(dim=-1)` in fp16/bf16 — upcast to fp32 if needed for stability."
            ],
            answer: "Checklist:\n- Assert `d_model % n_heads == 0`, `d_h = d_model // n_heads`.\n- `scores = (q @ k.transpose(-2, -1)) / math.sqrt(d_h)` with shape `(B, H, T, T)`.\n- Causal mask registered with `register_buffer` (`torch.tril(torch.ones(max_T, max_T))`), sliced to `[:T, :T]`, applied with `masked_fill(..., float('-inf'))` before `F.softmax(dim=-1)`.\n- Output: `out = (attn @ v).transpose(1, 2).contiguous().view(B, T, D)` → `W_o(out)`.\n- Complexity: $O(B H T^2 d_h + B T D^2)$ compute, $O(B H T^2)$ attention memory.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-gqa-kv-cache",
            track: .ml, format: .mlCoding,
            title: "Grouped-Query Attention (GQA) with KV Cache",
            topic: "LLM Systems & Inference", difficulty: .hard, targetMinutes: 30, frequency: 5,
            prompt: "Implement Grouped-Query Attention supporting both **prefill** (`T > 1`, `kv_cache=None`) and **autoregressive decode** (`T = 1`, appending to `kv_cache = (k_cache, v_cache)`).\n\nHandle `n_heads` query heads and `n_kv_heads` key/value heads (`n_heads % n_kv_heads == 0`), returning `(output, new_kv_cache)` with correct causal masking when `kv_len > T`.",
            hints: [
                "Project K and V to `(B, T, n_kv_heads * d_h)`, then concat along the sequence dimension (`dim=2`) with cached K/V.",
                "Repeat K/V heads via `repeat_interleave(n_heads // n_kv_heads, dim=1)` (or broadcast via 5D view `(B, n_kv, group, T, d_h)` to avoid materializing copies!).",
                "Watch the causal mask when `past_len > 0`: query position $i \\in [0, T-1]$ attends to keys $0 \\dots \\text{past\\_len} + i$. During 1-token decode (`T == 1`), no mask is needed!"
            ],
            answer: "Checklist:\n- Separate projections `q: D -> H*d_h`, `k,v: D -> H_kv*d_h`.\n- Concat new K,V with cache on sequence dim (`dim=2`): `k = torch.cat([k_prev, k], dim=2)`.\n- Cache stores UN-repeated `n_kv_heads` tensors (that's the whole memory saving: factor `H / H_kv`!).\n- Causal mask for prefill / chunked prefill: `q_pos = torch.arange(past_len, past_len + T)[:, None]`, `k_pos = torch.arange(total_len)[None, :]`, mask where `k_pos > q_pos`.\n- Zero-copy GQA matmul option: reshape Q to `(B, H_kv, G, T, d_h)` and einsum / matmul against `(B, H_kv, 1, S, d_h)`.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-rope",
            track: .ml, format: .mlCoding,
            title: "Rotary Positional Embeddings (RoPE)",
            topic: "Transformers & Attention", difficulty: .medium, targetMinutes: 25, frequency: 5,
            prompt: "Implement RoPE from scratch in PyTorch: precompute `cos` and `sin` tables for head dimension $d$ and max sequence length $L$ with base $\\theta = 10000$, and apply the rotation to `Q` and `K` given token positions `pos` (supporting KV-cache offsets).\n\nExplain mathematically why $\\langle R_m q, R_n k \\rangle$ depends only on relative offset $m - n$.",
            hints: [
                "Frequencies: `inv_freq = 1.0 / (theta ** (torch.arange(0, d, 2).float() / d))`.",
                "Angles: `freqs = torch.outer(positions, inv_freq)` of shape `(T, d/2)`. Rotate pairs $(x_0, x_1) \\mapsto (x_0 \\cos\\alpha - x_1 \\sin\\alpha, x_0 \\sin\\alpha + x_1 \\cos\\alpha)$.",
                "Either split halves (`rotate_half`: `[-x2, x1]`) or adjacent pairs (`reshape(..., -1, 2)` / `torch.view_as_complex`)."
            ],
            answer: "Checklist:\n- Frequencies $\\theta_i = 10000^{-2i/d}$ for $i = 0, \\dots, d/2 - 1$.\n- Rotation applied ONLY to Q and K (never V), per head, BEFORE dot product.\n- Complex form: $(q_r + i q_i) e^{i m \\theta}$ gives $\\text{Re}[(q e^{im\\theta})(k e^{in\\theta})^*] = \\text{Re}[q k^* e^{i(m-n)\\theta}]$, which depends strictly on $m - n$ (since $R_m^T R_n = R_{n-m}$).\n- Supports decode offset by slicing `cos[start_pos : start_pos + T]`.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-softmax-ce-backward",
            track: .ml, format: .mlCoding,
            title: "Numerically Stable Softmax, Cross-Entropy & Analytical Backward",
            topic: "ML Coding (PyTorch/NumPy)", difficulty: .easy, targetMinutes: 20, frequency: 5,
            prompt: "In pure NumPy (no PyTorch autograd), implement:\n1. Numerically stable `log_softmax(logits)` and `cross_entropy(logits, targets)` for shape `(N, C)`.\n2. The exact analytical gradient `d_logits = dL / d(logits)`.\n3. Verify against finite differences.",
            hints: [
                "Subtract `m = logits.max(axis=-1, keepdims=True)` before exponentiating so $\\max(z - m) = 0$ and $\\exp$ never overflows.",
                "Use Log-Sum-Exp directly for cross-entropy: $-z_y + m + \\log\\sum_j e^{z_j - m}$ (avoid `log(softmax(z))` which underflows to `-inf`).",
                "Gradient simplifies cleanly to $\\frac{1}{N}(p - y_{\\text{one-hot}})$."
            ],
            answer: "Forward:\n- `shifted = z - z.max(axis=-1, keepdims=True)`\n- `lse = np.log(np.exp(shifted).sum(axis=-1, keepdims=True))`\n- `log_probs = shifted - lse`, `loss = -log_probs[np.arange(N), y].mean()`\n\nBackward:\n- `probs = np.exp(log_probs)`\n- `probs[np.arange(N), y] -= 1`\n- `d_logits = probs / N`\n\nFinite-diff check: `(f(z+eps) - f(z-eps)) / (2*eps)` matches to $< 10^{-6}$ in float64.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-layernorm-rmsnorm",
            track: .ml, format: .mlCoding,
            title: "LayerNorm & RMSNorm Forward + Backward (NumPy/PyTorch)",
            topic: "Deep Learning Mechanics", difficulty: .medium, targetMinutes: 25, frequency: 5,
            prompt: "Implement both `LayerNorm` and `RMSNorm` forward passes, plus the **analytical backward pass** for `LayerNorm` (returning `dx, dgamma, dbeta`) in pure NumPy/PyTorch tensors without autograd.",
            hints: [
                "RMSNorm drops mean-centering and bias: $y = \\frac{x}{\\sqrt{\\frac{1}{D}\\sum x_i^2 + \\varepsilon}} \\odot \\gamma$.",
                "For LayerNorm backward, let $\\hat x = (x - \\mu)/\\sigma$ and $dy_{\\text{hat}} = dy \\odot \\gamma$.",
                "Chain rule through $\\mu$ and $\\sigma$ gives $dx = \\frac{1}{D\\sigma}\\left(D\\, dy_{\\text{hat}} - \\sum dy_{\\text{hat}} - \\hat x \\sum (dy_{\\text{hat}} \\odot \\hat x)\\right)$."
            ],
            answer: "LayerNorm backward (along last dim $D$):\n- `dgamma = (dy * x_hat).sum(axis=0)`, `dbeta = dy.sum(axis=0)`\n- `u = dy * gamma`\n- `dx = (u - u.mean(-1, keepdims=True) - x_hat * (u * x_hat).mean(-1, keepdims=True)) / std`\n\nWhy RMSNorm is preferred in modern LLMs (Llama/Gemma): ~10–30% faster (one reduction instead of two, no mean subtraction or beta), virtually identical loss, re-centering invariance wasn't what stabilized training (re-scaling was).",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-sampling-beam",
            track: .ml, format: .mlCoding,
            title: "Temperature, Top-k, Top-p (Nucleus) Sampling & Beam Search",
            topic: "LLM Systems & Inference", difficulty: .medium, targetMinutes: 25, frequency: 4,
            prompt: "Implement a clean `sample_next_token(logits, temperature, top_k, top_p)` function in PyTorch, handling edge cases (`temperature == 0` greedy, `top_k`, `top_p` keeping at least the top-1 token!). Then outline / implement length-normalized Beam Search of width $B$.",
            hints: [
                "Apply temperature scaling `logits / T`, then top-k masking, then sort descending for top-p cumulative probabilities.",
                "Classic top-p bug: if the single top token already has prob $> p$, naive `cumsum <= p` masks EVERYTHING! Shift the cumulative mask right by 1 (`sorted_mask[..., 1:] = cumprobs[..., :-1] > top_p; sorted_mask[..., 0] = False`).",
                "Scatter the sorted mask back to original vocab indices, set masked logits to `-inf`, softmax, `torch.multinomial`."
            ],
            answer: "Checklist:\n- `T == 0` → `argmax` directly (avoid div-by-zero).\n- Top-k: find k-th value via `torch.topk`, mask `< kth` to `-inf`.\n- Top-p: sort probs descending, compute `cumprobs`, shift mask right by 1 so the token that pushes cumulative prob over `top_p` is KEPT (and token 0 is always kept).\n- Beam search: track `B` sequences with sum of log-probs; at each step expand `B * V` candidates, keep top `B`, move completed `<EOS>` beams to finished pool with length penalty $\\text{score} / L^\\alpha$.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-bpe-tokenizer",
            track: .ml, format: .mlCoding,
            title: "Byte-Pair Encoding (BPE) Trainer & Encoder",
            topic: "ML Coding (PyTorch/NumPy)", difficulty: .medium, targetMinutes: 25, frequency: 4,
            prompt: "Implement byte-level BPE from scratch in Python:\n1. `train(text, vocab_size)` starting from raw UTF-8 bytes `0..255`, iteratively merging the most frequent adjacent pair.\n2. `encode(text)` applying learned merges in priority order.\n3. `decode(ids)` returning the UTF-8 string (handling invalid byte sequences gracefully).",
            hints: [
                "Represent merges as an ordered list `[(p0, p1) -> new_id]` and a rank dict `{(p0, p1): merge_index}`.",
                "Crucial `encode` trap: DON'T merge greedily left-to-right blindly or re-scan all rules in O(M * N) if avoidable — at each step pick the pair present in the token sequence with the *lowest merge rank*!",
                "Decode by concatenating byte strings for each token ID and calling `.decode('utf-8', errors='replace')`."
            ],
            answer: "Checklist:\n- Base vocab: `bytes([i])` for `i in range(256)`.\n- Train loop: count adjacent pairs, pick max (break ties deterministically), replace non-overlapping occurrences, record `merges[(a, b)] = next_id` and `vocab[next_id] = vocab[a] + vocab[b]`.\n- Encode: repeatedly find `pair = min(pairs_in_seq, key=lambda p: merges.get(p, inf))`, break if not in merges, else merge all occurrences of `pair`.\n- Real tokenizers (GPT-4/tiktoken) add regex pre-tokenization so merges never cross whitespace/punctuation boundaries.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-lora-linear",
            track: .ml, format: .mlCoding,
            title: "LoRA Linear Layer with Scaling & Weight Merging",
            topic: "Post-Training & RL", difficulty: .easy, targetMinutes: 20, frequency: 4,
            prompt: "Implement `LoRALinear(nn.Module)` wrapping a frozen `nn.Linear(in_features, out_features)` with rank $r$, scaling $\\alpha$, and LoRA dropout. Include `merge_weights()` and `unmerge_weights()` for zero-overhead inference. Explain the initialization of $A$ and $B$.",
            hints: [
                "Freeze base weight (`requires_grad = False`). Compute `base(x) + (dropout(x) @ A.T @ B.T) * (alpha / r)`.",
                "Initialize $A$ with Kaiming uniform (or small Gaussian) and $B = 0$ so $\\Delta W = B A = 0$ at step 0 (preserving exact pretrained behavior!).",
                "Why NOT initialize both $A$ and $B$ to 0? Because gradients $\\partial L / \\partial A \\propto B^T$ and $\\partial L / \\partial B \\propto A^T$ would both be identically zero!"
            ],
            answer: "Checklist:\n- `A`: shape `(r, in_features)`, Kaiming init; `B`: shape `(out_features, r)`, zeros init.\n- Forward: `F.linear(x, W, bias) + F.linear(F.linear(drop(x), A), B) * (alpha / r)`.\n- `merge_weights()`: `with torch.no_grad(): W += (B @ A) * (alpha / r)` (track `merged` flag so calling twice doesn't double-add!).\n- Memory savings: optimizer states (Adam $m, v$) shrink from $O(d_{\\text{in}} d_{\\text{out}})$ to $O(r(d_{\\text{in}} + d_{\\text{out}}))$.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-adamw",
            track: .ml, format: .mlCoding,
            title: "AdamW Optimizer from Scratch",
            topic: "Optimization & Training", difficulty: .easy, targetMinutes: 20, frequency: 5,
            prompt: "Implement `AdamW` from scratch in PyTorch (subclassing `torch.optim.Optimizer` or clean step function) with `lr`, `betas=(0.9, 0.999)`, `eps=1e-8`, and decoupled `weight_decay`. Show explicitly where AdamW differs from Adam + L2 regularization.",
            hints: [
                "Per-parameter state: `step`, `exp_avg` ($m_t$), `exp_avg_sq` ($v_t$).",
                "In Adam + L2, weight decay is added to the gradient $g_t \\leftarrow g_t + \\lambda \\theta_{t-1}$ BEFORE updating $m_t, v_t$, so the decay gets scaled by $1/\\sqrt{v_t}$.",
                "In AdamW, decay directly updates parameters: $\\theta_t \\leftarrow \\theta_{t-1}(1 - \\eta \\lambda) - \\eta \\frac{\\hat m_t}{\\sqrt{\\hat v_t} + \\varepsilon}$."
            ],
            answer: "Inside `@torch.no_grad()`:\n1. `t += 1`\n2. Decoupled decay: `p.mul_(1 - lr * wd)`\n3. `m = b1 * m + (1 - b1) * g`; `v = b2 * v + (1 - b2) * g * g`\n4. Bias correction: `m_hat = m / (1 - b1**t)`, `v_hat = v / (1 - b2**t)`\n5. `p.addcdiv_(m_hat, v_hat.sqrt().add_(eps), value=-lr)`\n\nNote: exclude 1D params (LayerNorm/RMSNorm gains and biases) from weight decay.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-flash-online-softmax",
            track: .ml, format: .mlCoding,
            title: "Tiled Online Softmax (FlashAttention Core Algorithm)",
            topic: "LLM Systems & Inference", difficulty: .hard, targetMinutes: 30, frequency: 5,
            prompt: "Write a clean NumPy/PyTorch reference implementation of **tiled attention with online softmax** over blocks of $K, V$ (block size $B_c$), computing the exact same output as standard `softmax(QK^T / sqrt(d)) V` without ever materializing the full $T \\times T$ matrix.",
            hints: [
                "Maintain running per-query-row statistics across K/V tiles: running max $m_i$, running denominator $l_i$, and unnormalized output accumulator $O_i$.",
                "When a new block produces scores $S_{ij}$ with block max $\\tilde m = \\max(S_{ij})$, update $m_{\\text{new}} = \\max(m_i, \\tilde m)$.",
                "Rescale previous accumulators by $\\alpha = e^{m_i - m_{\\text{new}}}$ and add $\\beta = e^{S_{ij} - m_{\\text{new}}}$: $l_{\\text{new}} = \\alpha l_i + \\sum \\beta$, $O_{\\text{new}} = \\alpha O_i + \\beta V_j$; divide $O / l$ at the end."
            ],
            answer: "Per query block $Q_i$ (init $m = -\\infty$, $l = 0$, $O = 0$):\nFor each K/V block $(K_j, V_j)$:\n- `S = Q_i @ K_j.T / sqrt(d)`\n- `m_new = np.maximum(m, S.max(axis=-1, keepdims=True))`\n- `p = np.exp(S - m_new)`\n- `alpha = np.exp(m - m_new)`\n- `l = alpha * l + p.sum(axis=-1, keepdims=True)`\n- `O = alpha * O + p @ V_j`\n- `m = m_new`\nFinally `O = O / l`. Memory drops from $O(T^2)$ HBM writes to $O(T)$ because tiles stay in SRAM!",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-kmeans-numpy",
            track: .ml, format: .mlCoding,
            title: "Vectorized K-Means++ in Pure NumPy",
            topic: "Classical ML & Stats", difficulty: .easy, targetMinutes: 20, frequency: 4,
            prompt: "Implement K-Means with **K-Means++ initialization** in vectorized NumPy (no Python loops over individual data points). Handle empty clusters gracefully and return `(centroids, labels, inertia)`.",
            hints: [
                "Compute squared distances `(N, K)` cleanly via `((X[:, None, :] - C[None, :, :])**2).sum(axis=-1)` or `||X||^2 + ||C||^2 - 2 X @ C.T` (clip at 0 for float error!).",
                "K-Means++: pick centroid 0 uniformly; for each subsequent centroid, sample point $x$ with probability proportional to $D(x)^2 = \\min_{c \\in C} \\|x - c\\|_2^2$.",
                "If a cluster becomes empty, re-seed it to the data point furthest from its assigned centroid."
            ],
            answer: "Checklist:\n- Vectorized distance matrix `(N, K)`.\n- K-Means++ $D^2$ weighted sampling (`probs = d2 / d2.sum()`).\n- Update step: compute mean per cluster, re-seed empty clusters, stop when `np.allclose(new_C, C, atol=tol)`.\n- Complexity: $O(I \\cdot N \\cdot K \\cdot D)$.\n- Known limitations: assumes spherical equal-variance clusters, sensitive to feature scaling (standardize first), converges to local minimum.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-logistic-regression",
            track: .ml, format: .mlCoding,
            title: "L2-Regularized Logistic Regression (Gradient & Hessian)",
            topic: "Classical ML & Stats", difficulty: .easy, targetMinutes: 20, frequency: 4,
            prompt: "Implement binary L2-regularized Logistic Regression in pure NumPy with stable sigmoid & BCE loss, mini-batch SGD (or IRLS / Newton's method), and derive both the gradient and the Hessian showing why the objective is strictly convex.",
            hints: [
                "Stable sigmoid: for $z \\ge 0$, $\\frac{1}{1 + e^{-z}}$; for $z < 0$, $\\frac{e^z}{1 + e^z}$. Stable BCE from logits: $\\max(z, 0) - z y + \\log(1 + e^{-|z|})$.",
                "Gradient: $\\nabla_w L = \\frac{1}{N} X^T(\\sigma(Xw) - y) + \\lambda w$ (don't regularize the bias!).",
                "Hessian: $H = \\frac{1}{N} X^T W X + \\lambda I$ where $W = \\text{diag}(p_i(1 - p_i)) \\succ 0$."
            ],
            answer: "Because $p_i(1-p_i) > 0$, $X^T W X \\succeq 0$, and adding $\\lambda I$ ($\\lambda > 0$) makes $H \\succ 0$ everywhere — strictly convex with a unique global minimum!\n\nWatch out for: overflow in `exp(-z)` on large negative logits, regularizing the intercept term, and feature standardization.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-clip-infonce",
            track: .ml, format: .mlCoding,
            title: "Symmetric Contrastive (CLIP / InfoNCE) Loss",
            topic: "ML Coding (PyTorch/NumPy)", difficulty: .medium, targetMinutes: 20, frequency: 4,
            prompt: "Implement the symmetric CLIP InfoNCE contrastive loss given image embeddings `I` `(B, D)`, text embeddings `T` `(B, D)`, and learnable `logit_scale` (log-temperature). Explain the role of L2 normalization, temperature clamping, and batch size.",
            hints: [
                "L2-normalize both `I` and `T` along `dim=-1` so dot products are cosine similarities in `[-1, 1]`.",
                "Compute `logits = (I @ T.T) * logit_scale.exp().clamp(max=100.0)` of shape `(B, B)`.",
                "Labels are `torch.arange(B)`. Average `CE(logits, labels)` (image→text) and `CE(logits.T, labels)` (text→image)."
            ],
            answer: "Checklist:\n- `I = F.normalize(I, dim=-1)`, `T = F.normalize(T, dim=-1)`.\n- `logits = I @ T.T * scale` (`scale` clamped $\\le 100$ to prevent training instability/collapse).\n- `labels = torch.arange(B, device=I.device)`.\n- `loss = 0.5 * (F.cross_entropy(logits, labels) + F.cross_entropy(logits.T, labels))`.\n- Larger batch size $B$ provides more in-batch negatives (harder contrast → better representations; in DDP, gather embeddings across GPUs while preserving local gradients!).",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-mini-autograd",
            track: .ml, format: .mlCoding,
            title: "Reverse-Mode Autograd Engine (DAG + Topo Sort)",
            topic: "Deep Learning Mechanics", difficulty: .medium, targetMinutes: 25, frequency: 4,
            prompt: "Implement a minimal scalar (or tensor) reverse-mode autograd `Value` class supporting `+`, `*`, `**`, `relu`, and `.backward()`. Handle shared nodes in a DAG correctly (diamond graph where $x$ feeds two branches).",
            hints: [
                "Each node stores `data`, `grad = 0.0`, `_prev` parents, and a `_backward` closure.",
                "Diamond-graph bug #1: you MUST accumulate gradients with `+=` (never `=`).",
                "Diamond-graph bug #2: you MUST run `_backward` in reverse topological order (DFS post-order reversed) so a node's full upstream gradient is accumulated before propagating to its children."
            ],
            answer: "Checklist:\n- DFS topological sort with `visited` set.\n- Set `self.grad = 1.0`, iterate `for node in reversed(topo): node._backward()`.\n- Always accumulate `+=` on parent `.grad`.\n- For tensor autograd, also handle broadcasting in backward by summing gradients back along broadcasted dimensions!",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-moe-router",
            track: .ml, format: .mlCoding,
            title: "Sparse Mixture-of-Experts (MoE) Top-K Router & Load-Balance Loss",
            topic: "Transformers & Attention", difficulty: .hard, targetMinutes: 30, frequency: 5,
            prompt: "Implement a Sparse **Mixture-of-Experts** FFN layer in PyTorch (`num_experts=E`, `top_k=K`).\n\nRequirements:\n- Gating linear layer `gate(D -> E)`, top-$K$ selection + softmax renormalization over selected experts.\n- Compute the **Switch Transformer auxiliary load-balancing loss** $\\mathcal{L}_{\\text{aux}} = E \\sum_{i=1}^E f_i P_i$ so experts don't collapse to 1 expert.",
            hints: [
                "Flatten `(B, T, D)` to `(N, D)` tokens. `probs = F.softmax(gate(x), dim=-1)`, `top_vals, top_idx = probs.topk(K, dim=-1)`, renormalize `weights = top_vals / top_vals.sum(dim=-1, keepdim=True)`.",
                "Dispatch tokens per expert using boolean mask `mask = (top_idx == e)` and accumulate `out[tok_idx] += w * expert(x[tok_idx])`.",
                "`f_i` = fraction of tokens routed to expert $i$ (non-differentiable); `P_i` = mean router probability assigned to expert $i$ (differentiable!)."
            ],
            answer: "Checklist:\n- Top-K probabilities renormalized cleanly.\n- Auxiliary balance loss uses differentiable `P_i` multiplied by empirical fraction `f_i` (minimized at uniform $1/E$).\n- Note modern alternative: DeepSeek-V3 auxiliary-loss-free dynamic bias updates per expert!",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-swiglu-ffn",
            track: .ml, format: .mlCoding,
            title: "SwiGLU Feed-Forward Block & Hidden-Dim Parameter Matching",
            topic: "Deep Learning Mechanics", difficulty: .easy, targetMinutes: 15, frequency: 4,
            prompt: "Implement the Llama-style **SwiGLU** FFN (`W_gate`, `W_up`, `W_down`) in PyTorch.\n\nExplain why its intermediate width is set to $\\frac{8}{3} d$ (rounded to a multiple of 256) instead of $4d$, and how to fuse `W_gate` + `W_up` into a single GEMM.",
            hints: [
                "$\\operatorname{SwiGLU}(x) = (\\operatorname{SiLU}(x W_{\\text{gate}}) \\odot (x W_{\\text{up}})) W_{\\text{down}}$.",
                "Standard FFN has 2 matrices of size $d \\times 4d = 8d^2$ params; SwiGLU has 3 matrices of size $d \\times d_{\\text{ff}}$, so $3 d_{\\text{ff}} = 8d \\implies d_{\\text{ff}} = \\frac{8}{3}d$.",
                "Fuse `W_gate` and `W_up` into one `Linear(d, 2 * d_ff)` and `.chunk(2, dim=-1)` for better GPU occupancy!"
            ],
            answer: "Checklist:\n- Bias-free `Linear` layers (`bias=False`), fused `w_gate_up` projection + `F.silu(gate) * up`.\n- Parameter-matched $d_{\\text{ff}} = \\frac{8}{3}d$ rounded up to a Tensor Core friendly multiple (e.g. 256).",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-speculative-verify",
            track: .ml, format: .mlCoding,
            title: "Speculative Decoding Exact Rejection Sampling Loop",
            topic: "LLM Systems & Inference", difficulty: .hard, targetMinutes: 30, frequency: 4,
            prompt: "Implement the **exact speculative decoding verification step**: given draft tokens $x_1,\\dots,x_K$, draft probabilities $q_1,\\dots,q_K$, and target model probabilities $p_1,\\dots,p_{K+1}$ computed in one parallel forward pass, accept/reject tokens and sample the bonus/corrected token so the output distribution is **provably identical** to $p$.",
            hints: [
                "For each step $i=1\\dots K$: accept $x_i$ with probability $\\min(1, p_i(x_i) / q_i(x_i))$.",
                "On the FIRST rejection at position $i$, resample from the residual distribution $p'_i(x) = \\operatorname{norm}(\\max(0, p_i(x) - q_i(x)))$ and STOP!",
                "If ALL $K$ draft tokens are accepted, sample one bonus token from $p_{K+1}$ (yielding $K+1$ tokens in 1 target forward pass!)."
            ],
            answer: "Checklist:\n- Acceptance prob `min(1, p[i, x_i] / q[i, x_i])`.\n- Residual distribution `torch.clamp(p_i - q_i, min=0)`, normalized by its sum.\n- Exact proof: $P(\\text{emit } x) = q(x)\\min(1, p(x)/q(x)) + (1 - \\alpha)\\frac{\\max(0, p(x)-q(x))}{1-\\alpha} = \\min(p(x), q(x)) + \\max(0, p(x)-q(x)) = p(x)$!",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-linear-attention-delta",
            track: .ml, format: .mlCoding,
            title: "Causal Linear Attention & Recurrent State Form",
            topic: "Transformers & Attention", difficulty: .hard, targetMinutes: 30, frequency: 4,
            prompt: "Implement **Causal Linear Attention** with feature map $\\phi(x) = \\operatorname{elu}(x) + 1$ in BOTH forms in PyTorch and assert numerical equivalence:\n1. Parallel $O(T^2)$ form for reference.\n2. Linear-time $O(T d^2)$ recurrent state form $S_t = S_{t-1} + \\phi(k_t) v_t^\\top$, $z_t = z_{t-1} + \\phi(k_t)$.",
            hints: [
                "In recurrent mode: maintain state matrix $S \\in \\mathbb{R}^{B \\times H \\times d_k \\times d_v}$ and normalizer vector $z \\in \\mathbb{R}^{B \\times H \\times d_k}$.",
                "At step $t$: `S = S + einsum('bhk,bhv->bhkv', phi_k, v)`, `z = z + phi_k`, `out = einsum('bhk,bhkv->bhv', phi_q, S) / (einsum('bhk,bhk->bh', phi_q, z).unsqueeze(-1) + 1e-6)`.",
                "Bonus: explain how DeltaNet improves this by erasing old value before writing: $S_t = S_{t-1}(I - \\beta_t k_t k_t^\\top) + \\beta_t v_t k_t^\\top$!"
            ],
            answer: "Checklist:\n- Exact match between masked $(\\phi(Q)\\phi(K)^\\top) V$ and recurrent $S_t$ update ($< 10^{-5}$ max diff).\n- $O(1)$ per-token decode memory (fixed $d_k \\times d_v$ state vs growing KV cache!).\n- Discuss associative recall limitation of additive updates and why decay (GLA/Mamba2) or delta-rule erasure fixes state collisions.",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-dpo-loss",
            track: .ml, format: .mlCoding,
            title: "Direct Preference Optimization (DPO) Loss",
            topic: "Post-Training & RL", difficulty: .medium, targetMinutes: 25, frequency: 5,
            prompt: "Implement the **DPO loss** given policy log-probs and frozen reference log-probs for chosen ($y_w$) and rejected ($y_l$) completions, with completion masks (excluding prompt tokens) and inverse temperature $\\beta$.\n\nDerive why the reward model cancels out of the Bradley-Terry objective.",
            hints: [
                "Sum token log-probs ONLY over response tokens (mask out prompt + padding tokens): $\\log \\pi(y \\mid x) = \\sum_{t \\in \\text{resp}} \\log \\pi(y_t \\mid x, y_{<t})$.",
                "Implicit reward: $r(x,y) = \\beta \\log \\frac{\\pi_\\theta(y\\mid x)}{\\pi_{\\text{ref}}(y\\mid x)}$.",
                "Loss: $-\\log \\sigma\\big(\\beta [(\\log\\pi_\\theta(y_w) - \\log\\pi_{\\text{ref}}(y_w)) - (\\log\\pi_\\theta(y_l) - \\log\\pi_{\\text{ref}}(y_l))]\\big)$ via `-F.logsigmoid(...)`."
            ],
            answer: "Checklist:\n- Shift logits/labels by 1, gather token log-probs with `F.log_softmax`, mask prompt tokens, sum over completion length.\n- Use `-F.logsigmoid(beta * (chosen_logratios - rejected_logratios)).mean()` for numerical stability.\n- Mention failure mode: both chosen AND rejected log-probs can drift down together while their margin widens (length bias / off-policy drift).",
            sourceLabel: "ML From Scratch"
        ),
        PrepItem(
            id: "ml:code-top-p-sampling",
            track: .ml, format: .mlCoding,
            title: "Temperature, Top-K & Top-P (Nucleus) Sampling",
            topic: "LLM Systems & Inference", difficulty: .easy, targetMinutes: 20, frequency: 4,
            prompt: "Implement batched `sample_next_token(logits, temperature, top_k, top_p)` in PyTorch cleanly handling `temperature == 0` (greedy), `top_k`, and `top_p` without ever zeroing out ALL tokens.",
            hints: [
                "Scale `logits = logits / temperature`, optionally mask all tokens outside top-k to `-inf`.",
                "For top-p: sort probs descending, compute `cumprobs = probs.cumsum(dim=-1)`. Shift the mask right by 1 (`remove = cumprobs > top_p; remove[..., 1:] = remove[..., :-1].clone(); remove[..., 0] = False`) so the token crossing `top_p` is KEPT!",
                "Scatter mask back to original indices (or sample from sorted probs and map via `sorted_indices.gather`)."
            ],
            answer: "Checklist:\n- Greedy shortcut when `temperature <= 0`: `logits.argmax(dim=-1)`.\n- Shifted cumulative mask guarantees at least the top-1 token survives even when $p_1 > \\text{top\\_p}$.\n- Re-normalize masked probabilities before `torch.multinomial(..., num_samples=1)`.",
            sourceLabel: "ML From Scratch"
        ),
    ]

    // MARK: - ML Theory & Systems (10–15 min Cold Recall & Derivations)

    public static let mlTheory: [PrepItem] = [
        PrepItem(
            id: "ml:theory-flops-kv-memory",
            track: .ml, format: .mlTheory,
            title: "Transformer FLOPs (6ND) & KV-Cache Memory Math",
            topic: "LLM Systems & Inference", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "Derive from first principles:\n1. Why training a dense Transformer of $N$ parameters on $D$ tokens costs $\\approx 6ND$ FLOPs (forward vs backward).\n2. Exact KV-cache memory in bytes for a model with $L$ layers, $H_{kv}$ KV heads, head dim $d_h$, batch size $B$, sequence length $S$, precision $p$ bytes (e.g. compute for Llama-3 8B or 70B at $S=8192$, BF16).\n3. How much memory does AdamW training take per parameter in mixed precision?",
            hints: [
                "Each linear matmul parameter participates in 1 multiply-add = 2 FLOPs in forward, and 4 FLOPs in backward (2 for input grad + 2 for weight grad).",
                "KV cache stores 2 tensors (K and V) per layer per token per KV head.",
                "Mixed-precision AdamW stores FP32 master weights (4B), FP32 $m$ (4B), FP32 $v$ (4B), BF16 weights (2B), BF16/FP32 grads (2–4B)."
            ],
            answer: "1. **FLOPs:** $2N$ forward + $4N$ backward = **$6ND$** (ignoring attention $O(L S^2 d)$ at short-medium context; add $2 \\times 2 L S^2 d$ per fwd for long context).\n2. **KV cache:** $$2 \\cdot L \\cdot H_{kv} \\cdot d_h \\cdot B \\cdot S \\cdot p \\text{ bytes}.$$ Example (70B GQA: $L=80, H_{kv}=8, d_h=128$, BF16 $p=2$, $B=1, S=8192$): $2 \\cdot 80 \\cdot 8 \\cdot 128 \\cdot 2 \\cdot 8192 \\approx 2.68\\text{ GB}$ (vs $21.5\\text{ GB}$ with MHA!).\n3. **AdamW memory:** ~**16–18 bytes/param** (e.g. 7B model $\\approx 112\\text{–}126\\text{ GB}$ before activations).",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-prefill-decode-roofline",
            track: .ml, format: .mlTheory,
            title: "Arithmetic Intensity: Prefill vs Decode Bottlenecks",
            topic: "LLM Systems & Inference", difficulty: .medium, targetMinutes: 12, frequency: 5,
            prompt: "Explain why LLM **prefill** is compute-bound while **decode** (at small batch size) is memory-bandwidth-bound. Derive the critical batch size $B^*$ on an H100 (989 TFLOPS BF16, 3.35 TB/s HBM) where decode transitions from bandwidth-bound to compute-bound.",
            hints: [
                "Arithmetic intensity = FLOPs / Bytes moved from HBM.",
                "For a linear layer $W \\in \\mathbb{R}^{d \\times d}$ on $B$ tokens in BF16 (2 bytes): FLOPs $= 2 B d^2$, Bytes $\\approx 2 d^2$ (weights dominate when $B \\ll d$).",
                "Compare $B$ (FLOPs/byte) against GPU ridge point $= \\frac{\\text{Peak FLOPs/s}}{\\text{Memory BW}}$."
            ],
            answer: "Weight matmul arithmetic intensity is $\\frac{2 B d^2}{2 d^2} = B$ FLOPs/byte.\n\nH100 ridge point: $\\frac{989 \\times 10^{12}}{3.35 \\times 10^{12}} \\approx \\mathbf{295}$ FLOPs/byte!\n- **Prefill** processes $B \\cdot S \\gg 295$ tokens at once → **compute-bound**.\n- **Decode** at $B=1$ has intensity $\\approx 1$ → spends >99% of time loading weights from HBM (**memory-bandwidth-bound**). Continuous batching, GQA, quantization (INT4/FP8), and speculative decoding all directly attack this memory wall.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-attention-scaling-preln",
            track: .ml, format: .mlTheory,
            title: "Attention 1/√d_k Scaling & Pre-LN vs Post-LN",
            topic: "Transformers & Attention", difficulty: .easy, targetMinutes: 10, frequency: 5,
            prompt: "1. Prove why dividing attention dot products by $\\sqrt{d_k}$ keeps softmax gradients healthy. 2. Compare Pre-LN vs Post-LN Transformers: why does Pre-LN train without fragile warmup, and what is its potential downside (and fix like QK-Norm)?",
            hints: [
                "If $q_i, k_i$ are independent with mean 0, variance 1, what is $\\text{Var}(q \\cdot k)$?",
                "Large logits push softmax to near one-hot saturation where $\\frac{\\partial p_i}{\\partial z_j} = p_i(\\delta_{ij} - p_j) \\approx 0$.",
                "Trace the residual gradient path $\\frac{\\partial L}{\\partial x_0}$ through Post-LN vs Pre-LN."
            ],
            answer: "1. $\\text{Var}(q \\cdot k) = \\sum_{i=1}^{d_k} \\text{Var}(q_i k_i) = d_k$, so dividing by $\\sqrt{d_k}$ restores unit variance and keeps softmax out of vanishing-gradient saturation.\n2. **Pre-LN** ($x + F(\\text{LN}(x))$) preserves a clean identity gradient highway from loss to early layers (stable without long warmup), whereas Post-LN ($\text{LN}(x + F(x))$) scales gradients at every layer and blows up early-layer norms. Pre-LN downside: residual stream norm grows with depth and attention logits can still spike at scale → fixed by **QK-Norm** or logit soft-capping.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-distributed-training",
            track: .ml, format: .mlTheory,
            title: "Distributed Training: DDP vs ZeRO/FSDP vs TP vs PP",
            topic: "LLM Systems & Inference", difficulty: .hard, targetMinutes: 15, frequency: 5,
            prompt: "Compare **DDP**, **ZeRO-1/2/3 (FSDP)**, **Tensor Parallelism (TP)**, and **Pipeline Parallelism (PP)** across: (a) what is sharded, (b) communication primitives & volume, and (c) which interconnect (NVLink vs InfiniBand) each requires.",
            hints: [
                "DDP replicates everything and runs AllReduce on gradients.",
                "ZeRO-1 shards optimizer states; ZeRO-2 + grads; ZeRO-3/FSDP + parameters (AllGather before fwd/bwd, ReduceScatter after bwd).",
                "TP splits individual matmuls (column-parallel then row-parallel → 2 AllReduces per layer in fwd+bwd) so it needs ultra-low-latency intra-node NVLink."
            ],
            answer: "- **DDP:** Full model + opt replicated. Comm: 1 AllReduce of grads ($2N$ bytes). Fails when model + opt exceeds 1 GPU.\n- **ZeRO-1/2/3 (FSDP):** Shards opt / +grads / +weights across $P$ GPUs. FSDP does AllGather of weights + ReduceScatter of grads (total comm $3N$ vs DDP $2N$, overlapped with compute). Works well across nodes.\n- **TP (Megatron):** Splits MLP/Attention matrices across GPUs; requires synchronous AllReduce every layer → **intra-node NVLink only** (usually TP ≤ 8).\n- **PP:** Splits layers across stages; sends only activations (low bandwidth, good inter-node), but suffers pipeline bubbles (mitigated by 1F1B / interleaved schedules).",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-ppo-dpo-grpo",
            track: .ml, format: .mlTheory,
            title: "Post-Training: PPO vs DPO vs GRPO",
            topic: "Post-Training & RL", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "Derive the **DPO** objective from the KL-constrained RLHF objective $\\max_\\pi E[r(x,y)] - \\beta D_{\\text{KL}}(\\pi \\| \\pi_{\\text{ref}})$. Then contrast **PPO**, **DPO**, and **GRPO** in terms of memory overhead, online vs offline data, and why GRPO dominates verifiable reasoning (math/code).",
            hints: [
                "Closed-form optimal policy of the KL-regularized objective is $\\pi^*(y|x) = \\frac{1}{Z(x)} \\pi_{\\text{ref}}(y|x) \\exp(r(x,y)/\\beta)$.",
                "Invert for $r(x,y) = \\beta \\log \\frac{\\pi^*(y|x)}{\\pi_{\\text{ref}}(y|x)} + \\beta \\log Z(x)$ and plug into Bradley-Terry $P(y_w \\succ y_l) = \\sigma(r(y_w) - r(y_l))$ — the partition function $Z(x)$ cancels!",
                "GRPO drops the learned value/critic model (saving a full LLM copy!) by normalizing rewards across a group of $G$ sampled completions per prompt."
            ],
            answer: "**DPO loss:** $$-\\log \\sigma\\left(\\beta \\log\\frac{\\pi_\\theta(y_w|x)}{\\pi_{\\text{ref}}(y_w|x)} - \\beta \\log\\frac{\\pi_\\theta(y_l|x)}{\\pi_{\\text{ref}}(y_l|x)}\\right).$$\n- **PPO:** 4 models (policy, ref, reward, critic); online exploration, high memory & tuning complexity.\n- **DPO:** 2 models (policy, ref); simple supervised loss on preference pairs, but offline distribution shift can cause reward hacking / likelihood displacement.\n- **GRPO:** 2 models (policy, ref — no critic!); samples $G$ rollouts per prompt and computes group-normalized advantage $A_i = \\frac{r_i - \\mu_r}{\\sigma_r}$, ideal for verifiable rewards (code/math).",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-precision-quantization",
            track: .ml, format: .mlTheory,
            title: "Precision & Quantization: FP32 vs BF16 vs FP16 vs FP8/INT4",
            topic: "LLM Systems & Inference", difficulty: .easy, targetMinutes: 12, frequency: 5,
            prompt: "1. Compare the exponent/mantissa bits of FP32, BF16, and FP16. Why does FP16 require **dynamic loss scaling** while BF16 generally does not? 2. Explain **PTQ vs QAT**, and why activation outliers make W4A4 much harder than W4A16 (and how AWQ / SmoothQuant solve it).",
            hints: [
                "FP32: 1s / 8e / 23m. BF16: 1s / 8e / 7m (same dynamic range as FP32!). FP16: 1s / 5e / 10m (max ~65,504, min normal ~$6 \\times 10^{-5}$).",
                "Small gradients underflow to 0 in FP16 unless loss is multiplied up before backward and divided back before optimizer step.",
                "In LLMs, a tiny fraction of activation channels have huge magnitudes (outliers); scaling down outlier activations and absorbing the scale into weights (SmoothQuant) or protecting salient weight channels (AWQ) prevents clipping error."
            ],
            answer: "- **BF16** keeps FP32's 8-bit exponent ($10^{\\pm 38}$ range), avoiding gradient underflow/overflow without loss scaling, at lower mantissa precision.\n- **FP16** has only 5 exponent bits → requires dynamic loss scaling.\n- **W4A16** cuts decode memory traffic by 4× with tiny quality drop because weights are relatively uniform; **W4A4** struggles due to systematic activation outlier channels → **SmoothQuant** migrates quantization difficulty from activations to weights via per-channel scaling $Y = (X \\text{diag}(s)^{-1})(\\text{diag}(s) W)$.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-bias-variance-double-descent",
            track: .ml, format: .mlTheory,
            title: "Bias-Variance Decomposition & Double Descent",
            topic: "Classical ML & Stats", difficulty: .medium, targetMinutes: 12, frequency: 5,
            prompt: "1. Derive the exact MSE bias-variance decomposition $E[(y - \\hat f(x))^2] = \\text{Bias}^2 + \\text{Var} + \\sigma^2$. 2. Explain **Double Descent**: why does test error spike at the interpolation threshold ($P \\approx N$) and then decrease again in the overparameterized regime ($P \\gg N$)?",
            hints: [
                "Write $y - \\hat f = (f + \\varepsilon - E[\\hat f]) + (E[\\hat f] - \\hat f)$ and expand the square using $E[\\varepsilon] = 0$ and independence of $\\varepsilon$ and $\\hat f$.",
                "At $P = N$, there is a *unique* interpolating solution forced to fit noise violently (smallest singular value of $X$ approaches 0, exploding $\\|\\hat w\\|_2$).",
                "When $P \\gg N$, infinitely many interpolators exist, and GD/SGD finds the minimum-norm (smoothest) interpolator (implicit regularization)."
            ],
            answer: "1. $E[(y - \\hat f)^2] = (f(x) - E[\\hat f(x)])^2 + E[(\\hat f(x) - E[\\hat f(x)])^2] + \\sigma^2$.\n2. Near the interpolation threshold ($P \\approx N$), the model has zero wiggle room to fit noise without massive weight norms (variance spikes). Beyond $P \\gg N$, SGD's **implicit bias** selects a low-norm / smooth interpolator that fits the signal cleanly and absorbs noise in orthogonal high-dim directions without hurting test predictions.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-moe",
            track: .ml, format: .mlTheory,
            title: "Mixture of Experts (MoE): Routing & Load Balancing",
            topic: "Transformers & Attention", difficulty: .medium, targetMinutes: 12, frequency: 4,
            prompt: "Explain how a Sparse MoE Transformer layer works (top-$k$ routing, active vs total parameters). Why does naive top-$k$ routing suffer from **expert collapse**, and how do auxiliary load-balancing loss and auxiliary-loss-free bias balancing (DeepSeek-V3) fix it?",
            hints: [
                "Each token computes router logits $g(x) = \\text{softmax}(W_r x)$, picks top-$k$ experts, and sums $\\sum_{i \\in \\text{TopK}} g_i(x) E_i(x)$.",
                "Rich-get-richer feedback loop: whichever expert gets early updates has lower loss → router sends it more tokens → other experts starve.",
                "Aux loss penalizes $E \\sum_i f_i P_i$ (fraction of tokens routed × mean router prob); DeepSeek-V3 instead adds a dynamic per-expert bias $b_i$ to routing scores only (not gating weights), updated by load error so it never fights the main LM gradient."
            ],
            answer: "MoE decouples **model capacity** (total params) from **compute per token** (active params, e.g. top-2 of 8 or top-8 of 256), though all experts still sit in VRAM (memory-heavy).\n\nCollapse fix: Switch/Mixtral auxiliary loss $\\alpha E \\sum_i f_i P_i$ (minimized at uniform $1/E$), or aux-loss-free bias updates ($b_i \\leftarrow b_i \\pm \\gamma$ based on overload/underload) + shared always-on experts for common knowledge.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-speculative-decoding",
            track: .ml, format: .mlTheory,
            title: "Speculative Decoding: Why Output Distribution Is Exact",
            topic: "LLM Systems & Inference", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "A small draft model $q(x)$ proposes $K$ tokens; the target model $p(x)$ verifies all $K$ in one parallel forward pass. State the exact **acceptance rule** and **resampling distribution on rejection**, and prove that the resulting token is drawn *identically* from $p(x)$.",
            hints: [
                "Accept drafted token $x$ with probability $\\min\\left(1, \\frac{p(x)}{q(x)}\\right)$.",
                "On rejection, sample from the residual distribution $p'(x) = \\frac{\\max(0, p(x) - q(x))}{Z}$, where $Z = \\sum_y \\max(0, p(y) - q(y)) = 1 - \\sum_y \\min(p(y), q(y))$ = total rejection probability!",
                "Sum $P(\\text{emit } x) = P(\\text{draft } x \\text{ and accept}) + P(\\text{reject}) \\cdot p'(x)$."
            ],
            answer: "For any token $x$:\n- $P(\\text{draft } x \\text{ and accept}) = q(x) \\min(1, p(x)/q(x)) = \\min(p(x), q(x))$.\n- $P(\\text{reject any}) = 1 - \\sum_y \\min(p(y), q(y)) = \\sum_y \\max(0, p(y) - q(y)) = Z$.\n- $P(\\text{emit } x) = \\min(p(x), q(x)) + Z \\cdot \\frac{\\max(0, p(x) - q(x))}{Z} = p(x)$ identically!\n\nWhy it's fast: verifying $K$ tokens costs roughly the same HBM weight read as 1 decode token (memory-bandwidth bound).",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-gbdt-rf-metrics",
            track: .ml, format: .mlTheory,
            title: "GBDTs vs Random Forests, L1 vs L2, & PR-AUC vs ROC-AUC",
            topic: "Classical ML & Stats", difficulty: .easy, targetMinutes: 12, frequency: 5,
            prompt: "1. Contrast how Random Forests and Gradient Boosted Trees reduce error (variance vs bias). 2. Why does L1 regularization produce exact zeros while L2 only shrinks? 3. On a 0.5% positive-rate fraud dataset, why can ROC-AUC be 0.98 while the model is useless, and why prefer PR-AUC?",
            hints: [
                "RF averages deep, low-bias, high-variance decorrelated trees (bagging + feature subsampling). GBDT sequentially fits shallow, high-bias trees to negative gradients (residuals).",
                "Compare constraint geometry: the $\\ell_1$ diamond has corners on coordinate axes; the $\\ell_2$ ball is smooth. Equivalently, L1 subgradient has constant magnitude $\\lambda$ down to 0, whereas L2 gradient $2\\lambda w \\to 0$ as $w \\to 0$.",
                "FPR = FP / (FP + TN) stays tiny when TN is huge, hiding thousands of false positives; Precision = TP / (TP + FP) catches them immediately."
            ],
            answer: "1. **RF:** parallel variance reduction on deep trees. **GBDT:** sequential bias reduction (each tree fits $-\\partial L / \\partial \\hat y$; XGBoost uses 2nd-order Newton steps with Hessian $h_i$).\n2. **L1 sparsity:** constant penalty slope $\\lambda$ near zero snaps small coefficients to exact 0; L2 slope $2\\lambda w$ vanishes near 0.\n3. **Class imbalance:** ROC-AUC rewards huge TN counts; **PR-AUC** ignores TN and directly reflects precision at each recall level.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-init-gradients",
            track: .ml, format: .mlTheory,
            title: "Weight Initialization (Xavier / Kaiming) & Gradient Flow",
            topic: "Deep Learning Mechanics", difficulty: .easy, targetMinutes: 10, frequency: 4,
            prompt: "Derive the variance $\\text{Var}(w)$ required for a linear layer $y = W x$ ($x \\in \\mathbb{R}^{n_{\\text{in}}}$) to preserve activation variance forward through (a) linear/tanh activations (Xavier) and (b) ReLU activations (Kaiming). Why do residual networks scale the residual branch output projection by $1/\\sqrt{2L}$?",
            hints: [
                "$\\text{Var}(y_j) = n_{\\text{in}} \\text{Var}(w) \\text{Var}(x)$ assuming zero-mean independent $w, x$.",
                "ReLU zeroes half of a symmetric zero-mean distribution, cutting $E[a^2]$ in half!",
                "With $2L$ residual additions ($L$ attention + $L$ MLP), variances add as $1 + 2L \\cdot \\sigma_{\\text{branch}}^2$."
            ],
            answer: "- **Xavier/Glorot:** $\\text{Var}(w) = \\frac{1}{n_{\\text{in}}}$ (or $\\frac{2}{n_{\\text{in}} + n_{\\text{out}}}$ balancing fwd + bwd).\n- **Kaiming/He (ReLU):** $\\text{Var}(w) = \\frac{2}{n_{\\text{in}}}$ (factor of 2 compensates for half the pre-activations being zeroed).\n- **GPT-2 residual init:** scaling $W_O$ and $W_{\\text{down}}$ by $1/\\sqrt{2L}$ keeps the residual stream variance $O(1)$ regardless of depth $L$.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-rag-ann",
            track: .ml, format: .mlTheory,
            title: "Embeddings, HNSW/IVF Approximate Nearest Neighbors, & Hybrid Retrieval",
            topic: "ML System Design", difficulty: .medium, targetMinutes: 15, frequency: 4,
            prompt: "Design the retrieval stack for a 100M-document knowledge base with <50ms p99 latency. Compare **IVF-PQ** vs **HNSW** (memory, recall, updates), explain why **bi-encoder + BM25 + cross-encoder reranker** beats dense-only retrieval, and how you evaluate retrieval separately from generation.",
            hints: [
                "HNSW gives very high recall at low latency via multi-layer navigable small-world graphs, but graph edges eat lots of RAM and deletions are awkward; IVF-PQ compresses vectors massively at slight recall cost.",
                "Dense bi-encoders miss exact rare tokens (IDs, part numbers, error codes) that BM25 nails; fuse with Reciprocal Rank Fusion (RRF), then rerank top-50 with a cross-encoder that sees full query-doc cross-attention.",
                "Retrieval metrics: Recall@k, MRR, NDCG@k (measure before generation so you isolate retrieval vs LLM failures!)."
            ],
            answer: "Architecture:\n1. **Stage 1 (Recall, top-100):** Hybrid BM25 + Dense Bi-Encoder (HNSW if fits in RAM, or IVF-PQ / DiskANN at 100M+ scale) fused via RRF ($\\sum \\frac{1}{k + r_i}$).\n2. **Stage 2 (Precision, top-10):** Cross-encoder reranker (joint attention over `[query, doc]`, too slow for 100M docs, fast on 50–100).\n3. **Eval:** Decouple Retrieval (Recall@k, NDCG@k) from Generation (faithfulness/groundedness, answer correctness, latency).",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-ab-testing-evals",
            track: .ml, format: .mlTheory,
            title: "A/B Testing Power, Peeking, & LLM-as-Judge Pitfalls",
            topic: "ML System Design", difficulty: .medium, targetMinutes: 12, frequency: 4,
            prompt: "1. Write the sample-size scaling for a two-sample A/B test with MDE $\\delta$ and variance $\\sigma^2$. Why does stopping early when $p < 0.05$ inflate false positives, and how do you fix it? 2. Name 3 systematic biases of **LLM-as-a-Judge** evals and how to mitigate them.",
            hints: [
                "$n \\propto \\frac{\\sigma^2 (z_{\\alpha/2} + z_\\beta)^2}{\\delta^2}$ (halving MDE requires 4× the traffic!).",
                "Peeking = multiple testing across time; fixes: fixed horizon, group sequential testing (alpha spending), or always-valid p-values / sequential probability ratio tests. Use CUPED to shrink $\\sigma^2$ with pre-experiment covariates.",
                "LLM judge biases: position bias (prefers first answer), verbosity bias (prefers longer answers), self-preference bias."
            ],
            answer: "1. **$n \\approx 16 \\sigma^2 / \\delta^2$** per arm (for $\\alpha = 0.05, 80\\%$ power). Variance reduction via **CUPED** ($Y_{\\text{adj}} = Y - \\theta(X - \\bar X)$). Prevent peeking with pre-committed sample size or alpha-spending / sequential tests.\n2. **LLM Judge biases:** position bias (swap A/B and average), verbosity bias (length-controlled rubric or pairwise win-rate), self-preference (use a separate strong judge family + calibrate against a human-labeled gold set).",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-adam-generalization",
            track: .ml, format: .mlTheory,
            title: "AdamW vs SGD+Momentum, LR Warmup & Cosine Schedule",
            topic: "Optimization & Training", difficulty: .easy, targetMinutes: 10, frequency: 4,
            prompt: "1. Why does AdamW massively outperform plain SGD on Transformers (think Hessian spectrum / gradient noise across token frequencies and attention vs MLP)? 2. Why do we use linear **LR warmup** + **cosine / WSD decay**? 3. How should LR scale when you double batch size?",
            hints: [
                "Transformers have heavy-tailed gradient noise and wildly different curvature across layers (embeddings for rare tokens vs LayerNorm vs attention projections) — SGD uses one scalar LR for all coordinates.",
                "Early in training, Adam's second-moment estimate $v_t$ has high variance and large updates can break attention/LayerNorm geometry → warmup stabilizes curvature.",
                "Linear scaling ($\\eta \\propto B$) for SGD up to critical batch size; $\\sqrt{B}$ scaling often works better for Adam."
            ],
            answer: "1. **AdamW beats SGD on Transformers** due to per-coordinate preconditioning ($1/\\sqrt{v_t}$) handling heavy-tailed token gradients and ill-conditioned block Hessians (attention vs FFN vs embeddings).\n2. **Warmup** prevents early divergence while curvature and $v_t$ settle; **cosine / WSD (Warmup-Stable-Decay)** spends time exploring at high LR then anneals into a sharp minimum (WSD allows continuing training from the stable phase without committing to a fixed total horizon!).\n3. **Batch scaling:** $\\eta \\propto B$ (SGD) or $\\sqrt{B}$ (Adam) up to the critical batch size where gradient noise stops dominating.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-flash-attention-io",
            track: .ml, format: .mlTheory,
            title: "FlashAttention: HBM IO Complexity & Online Softmax",
            topic: "LLM Systems & Inference", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "1. Why is standard attention slow on GPUs even though its FLOPs are identical to FlashAttention?\n2. Derive the HBM read/write IO complexity of standard attention vs FlashAttention with SRAM size $M$ and head dim $d$.\n3. How does **online softmax** avoid materializing the $N \\times N$ attention matrix?",
            hints: [
                "Standard attention writes $S = QK^\\top$ ($O(N^2)$) to HBM, reads it for softmax, writes $P$ to HBM, reads $P$ for $PV$ — completely memory-bandwidth bound!",
                "Tile $Q, K, V$ into blocks fitting in fast on-chip SRAM ($B_c = B_r \\approx M/(4d)$); outer loop over $K, V$ (or $Q$ in FA2), inner loop accumulates $O$ in SRAM.",
                "Maintain running max $m$ and running denominator $l$; when a new block has higher max $m_{\\text{new}}$, rescale previous accumulator by $e^{m_{\\text{old}} - m_{\\text{new}}}$."
            ],
            answer: "1. Standard attention is **memory-bandwidth (HBM) bound**, materializing $N\\times N$ matrices ($S, P$) to slow HBM.\n2. Standard HBM IO: $\\Theta(Nd + N^2)$. FlashAttention HBM IO: $\\mathbf{\\Theta(N^2 d^2 / M)}$ — drastically lower when $M \\gg d^2$, with $O(N)$ auxiliary memory (only storing $(m, l)$ for backward recomputation!).\n3. Online softmax tracks $(m_i, l_i, O_i)$ per row tile and rescales prior partial sums whenever a new max is seen, producing exact attention without storing $P$.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-roofline-prefill-decode",
            track: .ml, format: .mlTheory,
            title: "Roofline Model: Prefill (Compute-Bound) vs Decode (Memory-Bound)",
            topic: "LLM Systems & Inference", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "An H100 has ~989 TFLOP/s BF16 compute and ~3.35 TB/s HBM bandwidth.\n\n1. What is its **arithmetic intensity ridge point** (FLOPs/byte)?\n2. Compute the arithmetic intensity of a linear layer during single-token decode (batch $B=1$) vs batched decode ($B=64$) vs prefill ($T=2048$).\n3. How do **continuous batching**, **GQA**, and **speculative decoding** attack the decode bottleneck?",
            hints: [
                "Ridge point $= \\frac{989 \\times 10^{12}}{3.35 \\times 10^{12}} \\approx 295$ FLOPs/byte.",
                "Reading weights in BF16 (2 bytes/param) and doing $2B$ FLOPs/param gives arithmetic intensity $\\approx B$ FLOPs/byte!",
                "So decode at $B=1$ has intensity $\\approx 1 \\ll 295$ (99%+ memory-bandwidth bound!). Speculative decoding verifies $K$ draft tokens in parallel, raising effective $B$ from $1$ to $K$!"
            ],
            answer: "1. Ridge point $\\approx \\mathbf{295\\text{ FLOPs/byte}}$.\n2. Linear matmul in BF16 has intensity $\\approx B \\cdot T$ FLOPs/byte (for $B\\cdot T \\ll d$): prefill ($T=2048$) is deeply **compute-bound**, while $B=1$ decode (intensity $\\approx 1$) is severely **memory-bandwidth bound**.\n3. **Continuous batching** increases $B$ dynamically; **GQA** shrinks KV-cache reads per step; **speculative decoding** uses a small draft model to propose $K$ tokens and verifies all $K$ in one target forward pass (exact distribution preserved via rejection sampling!).",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-distributed-parallelism",
            track: .ml, format: .mlTheory,
            title: "DP / FSDP (ZeRO) / Tensor / Pipeline Parallelism Trade-Offs",
            topic: "LLM Systems & Inference", difficulty: .hard, targetMinutes: 15, frequency: 4,
            prompt: "You are training a 70B parameter Transformer across 64× H100s (8 nodes × 8 GPUs connected by NVLink intra-node and InfiniBand inter-node).\n\n1. Compare memory footprint and communication collectives of **DDP**, **FSDP/ZeRO-3**, **Tensor Parallelism (TP)**, and **Pipeline Parallelism (PP)**.\n2. Which parallelism dimension goes intra-node vs inter-node, and why?",
            hints: [
                "TP requires two **All-Reduce** calls per Transformer layer on the critical path — demands high-bandwidth, low-latency **NVLink** (intra-node, typically TP=8).",
                "FSDP/ZeRO-3 shards weights, grads, and optimizer states across $N$ GPUs via All-Gather (forward/backward) + Reduce-Scatter (backward), overlapping communication with compute.",
                "PP sends only activations between stages (tiny bandwidth!) across nodes, at the cost of pipeline bubbles (mitigated by 1F1B / interleaved schedules)."
            ],
            answer: "1. **DDP**: replicates full model+opt, All-Reduces grads. **FSDP/ZeRO-3**: shards params/grads/opt $1/N$, All-Gather before layer + Reduce-Scatter grads. **TP**: splits MLP/Attention heads across GPUs (All-Reduce twice per layer). **PP**: splits layers across stages (point-to-point activations, bubble overhead).\n2. **TP inside the node (NVLink, TP=8)** because of latency-sensitive per-layer All-Reduces; **FSDP/DP and PP across nodes (InfiniBand)** where communication overlaps cleanly with layer compute.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-grpo-ppo-rlhf",
            track: .ml, format: .mlTheory,
            title: "PPO vs DPO vs GRPO for Reasoning & Alignment",
            topic: "Post-Training & RL", difficulty: .medium, targetMinutes: 15, frequency: 5,
            prompt: "Compare **PPO**, **DPO**, and **GRPO** (Group Relative Policy Optimization) for LLM post-training.\n\n1. What memory/complexity bottleneck in PPO does GRPO eliminate?\n2. How does GRPO compute advantages $A_i$, and why does it work so well with verifiable rewards (math/code)?\n3. Why can online RL (PPO/GRPO) outperform offline DPO on reasoning tasks?",
            hints: [
                "PPO requires a separate **Critic (Value) model** of comparable size to the policy (huge VRAM + noisy token-level GAE estimation).",
                "GRPO samples a group of $G$ rollouts $\\{o_1, \\dots, o_G\\}$ for the same prompt $q$ and normalizes reward within the group: $A_i = \\frac{r_i - \\operatorname{mean}(r)}{\\operatorname{std}(r)}$.",
                "Offline DPO suffers from distribution shift as the policy moves away from the static preference dataset; online RL explores and receives feedback on its own generations."
            ],
            answer: "1. GRPO drops the **value/critic network** entirely, saving ~50% model memory.\n2. GRPO estimates baseline from $G$ sampled completions per prompt: $A_i = (r_i - \\bar{r}) / \\sigma_r$, paired with a clipped surrogate ratio + KL penalty to $\\pi_{\\text{ref}}$. Ideal for verifiable math/code rewards where binary/rule-based scoring is cheap and exact.\n3. Online RL avoids offline distribution shift and enables test-time search/self-correction behaviors that never appear in fixed preference pairs.",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-quantization-outliers",
            track: .ml, format: .mlTheory,
            title: "LLM Quantization: FP8 / INT8 / INT4 & Activation Outliers",
            topic: "LLM Systems & Inference", difficulty: .medium, targetMinutes: 15, frequency: 4,
            prompt: "1. Why is **weight-only quantization (W4A16)** often lossless and fast for decode, whereas **W8A8** (quantizing activations too) is much harder?\n2. What are **activation outlier channels** in large Transformers, and how do LLM.int8(), SmoothQuant, or AWQ handle them?\n3. Compare FP8 vs INT8 dynamic range.",
            hints: [
                "Decode is memory-bandwidth bound reading weights → shrinking weights 4× directly speeds up decode ~3–4× even if math runs in FP16!",
                "Certain hidden channels exhibit huge magnitude spikes across tokens; per-tensor activation quantization wastes all precision levels on the outlier.",
                "SmoothQuant mathematically migrates quantization difficulty from activations into weights via a diagonal scaling factor $s$: $(X \\operatorname{diag}(s)^{-1})(\\operatorname{diag}(s) W)$."
            ],
            answer: "1. W4A16 cuts HBM weight traffic 4× (directly accelerating memory-bound decode) while keeping sensitive activations in FP16; W8A8 is needed for compute-bound prefill/large-batch Tensor Core speedup.\n2. Emergent outlier channels crush naive per-tensor activation scaling. **LLM.int8()** decomposes outlier columns in FP16; **SmoothQuant** rescales $X/s$ and $sW$ to balance range; **AWQ** protects the ~1% salient weights corresponding to large activation channels.\n3. FP8 (E4M3/E5M2) allocates exponent bits for wide dynamic range (handles outliers better than uniform INT8).",
            sourceLabel: "ML Theory"
        ),
        PrepItem(
            id: "ml:theory-chinchilla-inference-optimal",
            track: .ml, format: .mlTheory,
            title: "Chinchilla Scaling Laws vs Inference-Optimal Overtraining",
            topic: "Optimization & Training", difficulty: .easy, targetMinutes: 12, frequency: 5,
            prompt: "1. State the Chinchilla compute-optimal scaling rule relating parameter count $N$ and training tokens $D$ for fixed training compute $C \\approx 6ND$.\n2. Why do modern models (Llama-3 8B on 15T tokens!) deliberately train **far past** the Chinchilla optimum ($D/N \\approx 1800$ instead of $20$)?",
            hints: [
                "Chinchilla found $N \\propto C^{0.5}$ and $D \\propto C^{0.5}$, roughly **$D \\approx 20 N$** tokens per parameter for minimum loss at fixed *training* FLOPs.",
                "Chinchilla ignores **inference cost**! A smaller model served to millions of users amortizes extra training compute over billions of inference queries."
            ],
            answer: "1. Chinchilla minimizes loss for fixed *training* FLOPs $C \\approx 6ND$ by scaling $N$ and $D$ equally ($D \\approx 20N$).\n2. Modern labs optimize **total lifecycle cost (training + inference)** and latency: overtraining a smaller model (e.g., 8B on 15T tokens) matches a much larger Chinchilla-optimal model's loss while being drastically cheaper and faster to serve at inference.",
            sourceLabel: "ML Theory"
        ),
    ]

    // MARK: - Practical SWE & Systems Coding (Anduril / Stripe / Frontier Lab style)

    public static let practicalSWE: [PrepItem] = [
        PrepItem(
            id: "swe:sys-rate-limiter",
            track: .swe, format: .practical,
            title: "Token Bucket & Sliding Window Log Rate Limiter",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 30, frequency: 5,
            prompt: "Implement a thread-safe per-client `RateLimiter` supporting `allow(client_id, now) -> bool` with configurable `capacity` and `refill_rate`.\n\n1. Implement **Token Bucket** cleanly (lazy refill on access, no background thread needed).\n2. Contrast with **Sliding Window Log** and **Sliding Window Counter** (burstiness at boundaries, memory per client).\n3. How would you distribute this across multiple API servers with Redis?",
            hints: [
                "Store `(tokens, last_refill_time)` per client; on request: `tokens = min(capacity, tokens + (now - last) * rate)`. Watch out for monotonic clock vs wall clock!",
                "Guard per-client state with a lock (or striped locks) and consider evicting stale client entries so memory doesn't leak unboundedly.",
                "In Redis, use an atomic **Lua script** (read + refill + decrement in one round-trip, zero race conditions)."
            ],
            answer: "Checklist:\n- Lazy refill using monotonic timestamp; handle `now < last_refill` safely.\n- Thread safety (fine-grained/striped lock or atomic CAS) + TTL eviction of idle keys.\n- Distributed: single Redis Lua script or Redis cell; mention failure mode (fail-open vs fail-closed if Redis is down).",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-bounded-queue",
            track: .swe, format: .practical,
            title: "Thread-Safe Bounded Blocking Queue (Producer-Consumer)",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 25, frequency: 5,
            prompt: "Implement a thread-safe `BoundedBlockingQueue(capacity)` with `enqueue(item)` (blocks when full), `dequeue()` (blocks when empty), `close()` (wakes waiting threads cleanly), and optional timeout — using only a mutex and condition variable(s).",
            hints: [
                "ALWAYS wait in a `while` loop (`while len(q) == cap: not_full.wait()`), NEVER an `if`, because of spurious wakeups and racing threads.",
                "Use two condition variables (`not_full`, `not_empty`) sharing one mutex to avoid waking producers when a producer finishes.",
                "On `close()`, set a flag and `notify_all()` on both conditions so blocked callers don't deadlock forever."
            ],
            answer: "Checklist:\n- Circular ring buffer or `deque` with fixed capacity.\n- `while` loop predicate check around every `wait()`.\n- Proper lock acquisition/release (RAII / `with lock:`) and `notify()` after state mutation.\n- Clean shutdown semantics: `enqueue` raises/returns false after close; `dequeue` drains remaining items then returns sentinel/None.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-transactional-kv",
            track: .swe, format: .practical,
            title: "In-Memory KV Store with Nested Transactions & TTL",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 30, frequency: 5,
            prompt: "Build an in-memory KV store supporting `get(k, now)`, `set(k, v, ttl=None, now)`, `delete(k)`, plus **nested transactions**: `begin()`, `commit()`, `rollback()`.\n\nEnsure `delete` inside a transaction properly shadows an outer key, and `rollback` discards only the innermost transaction.",
            hints: [
                "Keep a stack of delta layers (`[dict]`): base store + one overlay dict per open transaction.",
                "Use a distinct `TOMBSTONE` sentinel in overlay layers to distinguish 'deleted in this txn' from 'not touched in this txn'!",
                "On `commit()`, merge top overlay into the layer beneath (preserving tombstones if still inside an outer txn, actually deleting keys when committing to the base layer)."
            ],
            answer: "Checklist:\n- Stack of overlays (`O(1)` `begin()` and `rollback()`, no full-store copying!).\n- Explicit `TOMBSTONE` marker for deletes inside transactions.\n- `get(k, now)` walks layers top-down, returning `None` on first tombstone or expired TTL.\n- `commit()` merges top into parent (keep tombstone if parent is also a txn; remove key if parent is base).",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-task-scheduler",
            track: .swe, format: .practical,
            title: "DAG Task Scheduler with Concurrency Limit & Retries",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 30, frequency: 5,
            prompt: "Given a DAG of tasks `(id, deps, run_fn, max_retries)` and a `max_concurrency` cap, implement an async/threaded executor that runs tasks as soon as all their dependencies succeed, detects cycles upfront, caps concurrent in-flight tasks, and fails fast (or propagates failure to downstream dependents).",
            hints: [
                "Compute `in_degree` and `dependents` adjacency list; validate acyclicity first via Kahn's algorithm.",
                "Seed ready queue with all `in_degree == 0` tasks; use a semaphore or worker pool capped at `max_concurrency`.",
                "When a task finishes, decrement `in_degree` of each dependent and enqueue any that hit 0."
            ],
            answer: "Checklist:\n- Upfront cycle detection (raise before executing anything!).\n- Event-driven completion: start newly unblocked tasks immediately rather than waiting layer-by-layer (BFS barriers waste throughput!).\n- Exponential backoff + jitter on retryable errors; mark downstream tasks skipped/failed on terminal failure.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-consistent-hashing",
            track: .swe, format: .practical,
            title: "Consistent Hashing Ring with Virtual Nodes",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 25, frequency: 4,
            prompt: "Implement a `ConsistentHashRing(replicas=100)` supporting `add_node(node)`, `remove_node(node)`, and `get_node(key)` (and `get_nodes(key, n)` returning $n$ distinct physical nodes for replication). Analyze key movement fraction when adding/removing a node.",
            hints: [
                "Hash `f\"{node}#{i}\"` for `i in range(replicas)` onto a sorted array of uint32/uint64 hashes + parallel node array (or balanced BST).",
                "Lookup with binary search (`bisect_left`), wrapping around to index 0 if past the largest hash.",
                "For `get_nodes(key, n)`, walk clockwise skipping virtual nodes belonging to already-picked physical nodes."
            ],
            answer: "Checklist:\n- Sorted ring + `bisect_left` gives $O(\\log(N \\cdot R))$ lookup.\n- Virtual nodes ($R \\approx 100\\text{–}200$) bound load skew to $O(1/\\sqrt{R})$.\n- Adding/removing 1 of $N$ nodes moves only $\\approx 1/N$ of keys (vs nearly 100% with `hash(k) % N`).\n- Replication walks clockwise deduplicating physical nodes.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-lfu-cache",
            track: .swe, format: .practical,
            title: "O(1) LFU Cache (with LRU Tie-Breaking)",
            topic: "Practical & Systems", difficulty: .hard, targetMinutes: 35, frequency: 4,
            prompt: "Implement an `LFUCache(capacity)` supporting `get(key)` and `put(key, value)` in strict **$O(1)$** average time, evicting the least-frequently-used key (breaking ties by least-recently-used).",
            hints: [
                "Maintain `key -> Node`, `freq -> DoublyLinkedList` (ordered by recency), and `min_freq`.",
                "On `get` or update: remove node from `freq_lists[f]`, increment `f`, insert at head of `freq_lists[f+1]`. If `f == min_freq` and `freq_lists[f]` is now empty, `min_freq += 1`.",
                "On new key insert: evict tail of `freq_lists[min_freq]` if full, insert new node at `freq = 1`, reset `min_freq = 1`."
            ],
            answer: "Checklist:\n- Handle `capacity == 0` cleanly.\n- Two hash maps + custom doubly linked list (sentinel head/tail nodes eliminate null pointer branches!).\n- `min_freq` only ever increments by 1 on promotion or resets to 1 on new insertion — no heap needed.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-wal-recovery",
            track: .swe, format: .practical,
            title: "Append-Only Log & Write-Ahead Log (WAL) Crash Recovery",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 30, frequency: 4,
            prompt: "Design and implement a crash-safe persistent key-value store backed by an append-only WAL file supporting `put`, `delete`, `get`, crash recovery on restart (including torn/partial tail writes!), and log compaction.",
            hints: [
                "Frame each log record with `[length][crc32][op][key_len][key][val]` so recovery can verify integrity.",
                "On startup, scan forward rebuilding the in-memory index; if the final record has truncated length or bad CRC, truncate the file back to the last valid offset.",
                "Compaction writes a fresh compacted snapshot to a temp file, `fsync`s it, and atomically `rename()`s it over the old log."
            ],
            answer: "Checklist:\n- CRC32 checksum per frame to detect partial/torn writes after power loss.\n- `fsync` before acknowledging durable writes (or group commit for throughput).\n- Atomic compaction via write-temp + `fsync` + `os.replace` (POSIX atomic rename) + directory `fsync`.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-streaming-topk",
            track: .swe, format: .practical,
            title: "Streaming Top-K Heavy Hitters (Exact Window vs Count-Min Sketch)",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 25, frequency: 4,
            prompt: "Design a service that reports the Top-K most frequent events over the last 5 minutes from a high-throughput stream.\n\n1. Implement an exact sliding-window top-K tracker for moderate cardinality.\n2. When cardinality reaches $10^8$ unique keys, design the approximate **Count-Min Sketch + Min-Heap** architecture and derive its error bounds.",
            hints: [
                "Bucket counts into 1-second (or 5-second) tumbling ring-buffer slices; maintain running aggregate map by adding incoming bucket and subtracting the expiring slice.",
                "Count-Min Sketch uses $d$ independent hash functions into $w$ counters: increment all $d$ cells, estimate frequency as $\\min_j C[j, h_j(x)]$ (never underestimates!).",
                "Width $w = \\lceil e / \\varepsilon \\rceil$ and depth $d = \\lceil \\ln(1/\\delta) \\rceil$ guarantee error $\\le \\varepsilon N$ with prob $\\ge 1 - \\delta$."
            ],
            answer: "Checklist:\n- Ring buffer of time buckets avoids storing every raw event timestamp.\n- CMS never underestimates (only overestimates due to collisions); pairing CMS with a size-$K$ min-heap tracks approximate heavy hitters in $O(d \\log K)$ per event and constant memory.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-limit-order-book",
            track: .swe, format: .practical,
            title: "Price-Time Priority Limit Order Book & Matching Engine",
            topic: "Practical & Systems", difficulty: .hard, targetMinutes: 35, frequency: 5,
            prompt: "Implement a single-symbol **Limit Order Book** supporting `add_order(id, side, price, qty)`, `cancel_order(id)`, and `modify_order(id, new_qty)` with strict **price-time (FIFO) priority**.\n\nTarget latencies: $O(1)$ cancel/lookup by `order_id`, $O(1)$ best bid/ask access, and clean partial-fill trade emissions.",
            hints: [
                "Use `order_id -> OrderNode` hash map for $O(1)$ cancel/modify, plus a per-price-level doubly linked list (FIFO queue) storing total level volume.",
                "Maintain sorted price levels (balanced BST / skip list / sorted map, or flat tick-indexed array if price range is bounded).",
                "Watch out for `modify_order`: decreasing quantity preserves queue priority; increasing quantity or changing price loses priority (cancel + re-insert at back!)."
            ],
            answer: "Checklist:\n- `order_id -> Node` map + doubly linked FIFO queue per price level = exact $O(1)$ cancellation (critical in HFT!).\n- Aggressive limit orders cross resting levels until filled or book price stops crossing; remainder rests on the book.\n- Remove empty price levels cleanly; handle IOC/FOK order flags and integer tick prices (never floats!).",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-lsm-bloom",
            track: .swe, format: .practical,
            title: "Mini LSM-Tree Storage Engine with MemTable, SSTables & Bloom Filters",
            topic: "Practical & Systems", difficulty: .hard, targetMinutes: 35, frequency: 4,
            prompt: "Design and implement the core data structures of an **LSM-Tree** (`put`, `delete`, `get`, `flush`, `compact`):\n1. Writable in-memory sorted MemTable + tombstone deletes.\n2. Flushing to immutable sorted SSTables with sparse index + per-table **Bloom Filter**.\n3. Multi-level read path and K-way merge compaction. Analyze write vs read vs space amplification.",
            hints: [
                "Read order: MemTable → Immutable MemTables → L0 SSTables (newest first, overlapping ranges!) → L1..Lk (non-overlapping key ranges).",
                "Bloom filter per SSTable skips disk reads for missing keys with false-positive rate $p \\approx (1 - e^{-kn/m})^k$ (optimal $k = \\frac{m}{n}\\ln 2$).",
                "Tombstones can only be physically dropped during compaction of the **bottommost** level!"
            ],
            answer: "Checklist:\n- Sequential append-only writes turn random writes into sequential disk IO (huge write throughput).\n- Bloom filter + fence pointers keep point reads fast despite multiple sorted runs.\n- K-way heap merge during compaction keeps newest sequence number per key and drops tombstones only at bottom level.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-circuit-breaker",
            track: .swe, format: .practical,
            title: "Circuit Breaker + Exponential Backoff & Hedged Requests",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 25, frequency: 4,
            prompt: "Implement a thread-safe `CircuitBreaker` (`CLOSED -> OPEN -> HALF_OPEN`) wrapping unreliable downstream RPCs.\n\n1. Track sliding-window failure rate / consecutive failures to trip `OPEN`.\n2. Allow bounded probe requests in `HALF_OPEN` after cooldown.\n3. Explain **jittered exponential backoff** and **hedged requests** (and why naive retries cause retry storms!).",
            hints: [
                "Use a monotonic clock and lock around state transitions; only allow a single (or $k$) probe in `HALF_OPEN` so you don't thundering-herd a recovering service.",
                "Full jitter (`uniform(0, min(cap, base * 2^attempt))`) decorrelates clients after an outage.",
                "Hedged requests fire a secondary idempotent request if the primary exceeds p95 latency, slashing tail latency at <5% extra load."
            ],
            answer: "Checklist:\n- Explicit 3-state FSM (`CLOSED`, `OPEN`, `HALF_OPEN`) with thread-safe transition guard.\n- Never retry non-idempotent writes without idempotency keys; enforce a **retry budget** (e.g. max 10% extra traffic) to prevent cascading collapse.\n- Full jitter prevents synchronized retry waves.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-thread-pool",
            track: .swe, format: .practical,
            title: "Thread Pool with Futures, Graceful Shutdown & Backpressure",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 30, frequency: 4,
            prompt: "Implement a fixed-size `ThreadPool(num_workers, max_queue)` returning a `Future` from `submit(fn, *args)` supporting `.result(timeout)` (propagating exceptions!), bounded backpressure, and `shutdown(wait=True)`.",
            hints: [
                "Wrap each submitted callable + a `Future` object (holding `done` event, `value`, `exception`) into a work item.",
                "Workers loop pulling from a bounded blocking queue until a shutdown sentinel/drained condition occurs.",
                "Propagate exceptions raised by `fn` into `future.set_exception(e)` so workers NEVER die silently on user errors!"
            ],
            answer: "Checklist:\n- Exception isolation inside worker loop so a crashing task never kills a worker thread.\n- Backpressure policy on full queue (block caller, reject with error, or caller-runs).\n- `shutdown(wait=True)` rejects new submits, lets queued tasks finish, and joins all worker threads cleanly.",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-distributed-lock-lease",
            track: .swe, format: .practical,
            title: "Distributed Lock Service with Leases & Fencing Tokens",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 25, frequency: 4,
            prompt: "Implement a lock/lease coordinator supporting `acquire(key, owner, ttl, now) -> (ok, fencing_token)`, `renew(key, owner, token, ttl, now)`, and `release(key, owner, token)`.\n\nExplain why TTL leases alone are UNSAFE under GC pauses / network delays, and how **monotonic fencing tokens** close the safety hole.",
            hints: [
                "Each successful `acquire` increments a strictly monotonic `fencing_token` counter.",
                "Scenario: Client A acquires lock (token 33), pauses for 30s (GC), lease expires, Client B acquires lock (token 34) and writes to storage; Client A wakes up and sends a stale write!",
                "The downstream storage server rejects any write with `token < max_seen_token_for_resource`."
            ],
            answer: "Checklist:\n- Strict ownership + token check on `renew` and `release` so an expired client cannot release another client's lock.\n- Monotonic fencing tokens validated by the **resource/storage server** guarantee mutual exclusion even under arbitrary pauses and clock skew (Kleppmann's Redlock critique).",
            sourceLabel: "Practical SWE"
        ),
        PrepItem(
            id: "swe:sys-scheduler-cron-heap",
            track: .swe, format: .practical,
            title: "Delayed Job Scheduler with Cancellation & Sleep/Wake Precision",
            topic: "Practical & Systems", difficulty: .medium, targetMinutes: 25, frequency: 4,
            prompt: "Implement a thread-safe `DelayedScheduler` supporting `schedule(run_at, fn) -> job_id`, `cancel(job_id)`, and `shutdown()` using a single dispatcher thread — WITHOUT busy-spinning (`while True: sleep(0.01)`).",
            hints: [
                "Min-heap ordered by `(run_at, seq, job_id)` protected by a mutex + condition variable.",
                "Dispatcher thread computes `wait_time = heap[0].run_at - now` and calls `cv.wait(timeout=wait_time)`.",
                "Whenever a new job arrives EARLIER than current heap top (or on shutdown), call `cv.notify()` to wake the dispatcher immediately! Use lazy cancellation (`cancelled` set) for $O(1)$ cancel."
            ],
            answer: "Checklist:\n- Condition variable timed wait eliminates busy polling.\n- Notify dispatcher whenever an earlier deadline is inserted.\n- Execute callbacks on a worker pool (not the dispatcher thread!) so slow jobs don't delay other due timers.\n- Lazy tombstone set gives $O(1)$ cancellation without $O(n)$ heap removal.",
            sourceLabel: "Practical SWE"
        ),
    ]
}
