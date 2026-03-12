;; AtomForge
;; A synthetic asset contract for nanotechnology sector exposure
;; Allows users to mint, hold, and burn synthetic nano-sector tokens
;; backed by STX collateral with price oracle integration.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED          (err u100))
(define-constant ERR-PAUSED                  (err u101))
(define-constant ERR-ZERO-AMOUNT             (err u102))
(define-constant ERR-INSUFFICIENT-BALANCE    (err u103))
(define-constant ERR-INSUFFICIENT-COLLATERAL (err u104))
(define-constant ERR-BELOW-MIN-RATIO         (err u105))
(define-constant ERR-POSITION-NOT-FOUND      (err u106))
(define-constant ERR-ORACLE-STALE            (err u107))
(define-constant ERR-INVALID-PRICE           (err u108))
(define-constant ERR-TRANSFER-FAILED         (err u109))
(define-constant ERR-ALREADY-INITIALIZED     (err u110))
(define-constant ERR-NOT-INITIALIZED         (err u111))
(define-constant ERR-LIQUIDATION-NOT-ALLOWED (err u112))
(define-constant ERR-ABOVE-DEBT-CEILING      (err u113))
(define-constant ERR-FEE-TOO-HIGH            (err u114))
(define-constant ERR-INVALID-PARAMETER       (err u115))

;; Collateral ratio precision: 1000000 = 100.000000%
;; Minimum collateral ratio: 150% = 1500000
(define-constant MIN-COLLATERAL-RATIO u1500000)

;; Liquidation threshold: 130% = 1300000
(define-constant LIQUIDATION-RATIO u1300000)

;; Liquidation bonus: 10% = 100000
(define-constant LIQUIDATION-BONUS u100000)

;; Precision factor for ratio calculations
(define-constant PRECISION u1000000)

;; Maximum mint fee: 5% = 50000
(define-constant MAX-MINT-FEE u50000)

;; Maximum burn fee: 5% = 50000
(define-constant MAX-BURN-FEE u50000)

;; Oracle price staleness window (in blocks, ~24 hours at 10 min/block)
(define-constant ORACLE-STALENESS-LIMIT u144)

;; ============================================================
;; DATA VARS
;; ============================================================

;; Whether the contract has been initialized
(define-data-var initialized bool false)

;; Whether minting/burning is paused
(define-data-var contract-paused bool false)

;; Total supply of synthetic NANO tokens (8 decimal places, like STX)
(define-data-var total-supply uint u0)

;; Global debt ceiling for synthetic NANO tokens
(define-data-var debt-ceiling uint u10000000000000) ;; 100,000 NANO default

;; Minting fee in PRECISION units (e.g., 3000 = 0.3%)
(define-data-var mint-fee uint u3000)

;; Burn fee in PRECISION units (e.g., 3000 = 0.3%)
(define-data-var burn-fee uint u3000)

;; Accumulated protocol fees (in uNANO)
(define-data-var protocol-fees-nano uint u0)

;; Accumulated protocol fees (in uSTX)
(define-data-var protocol-fees-stx uint u0)

;; Latest oracle price of NANO/STX in micro-units (8 decimal precision)
(define-data-var oracle-price uint u0)

;; Block height at which oracle price was last updated
(define-data-var oracle-last-update uint u0)

;; Oracle authority address (can push price updates)
(define-data-var oracle-authority principal CONTRACT-OWNER)

;; Treasury address for fee collection
(define-data-var treasury principal CONTRACT-OWNER)

;; Total collateral locked (in uSTX)
(define-data-var total-collateral-locked uint u0)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Synthetic NANO token balances per principal
(define-map balances principal uint)

;; Token transfer allowances: { owner, spender } -> amount
(define-map allowances { owner: principal, spender: principal } uint)

;; Collateralized debt positions (CDPs)
(define-map positions
  principal
  {
    collateral-stx: uint,  ;; uSTX deposited as collateral
    debt-nano:      uint,  ;; uNANO minted against this collateral
    opened-at:      uint   ;; block height when position was opened
  }
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; --- SIP-010 compatible reads ---

(define-read-only (get-name)
  (ok "AtomForge Nano Synthetic"))

(define-read-only (get-symbol)
  (ok "NANO"))

(define-read-only (get-decimals)
  (ok u8))

(define-read-only (get-total-supply)
  (ok (var-get total-supply)))

(define-read-only (get-balance (account principal))
  (ok (default-to u0 (map-get? balances account))))

(define-read-only (get-allowance (owner principal) (spender principal))
  (ok (default-to u0 (map-get? allowances { owner: owner, spender: spender }))))

;; --- Protocol state reads ---

(define-read-only (is-paused)
  (var-get contract-paused))

(define-read-only (is-initialized)
  (var-get initialized))

(define-read-only (get-oracle-price)
  (ok (var-get oracle-price)))

(define-read-only (get-oracle-last-update)
  (ok (var-get oracle-last-update)))

(define-read-only (get-debt-ceiling)
  (ok (var-get debt-ceiling)))

(define-read-only (get-mint-fee)
  (ok (var-get mint-fee)))

(define-read-only (get-burn-fee)
  (ok (var-get burn-fee)))

(define-read-only (get-protocol-fees)
  (ok {
    stx:  (var-get protocol-fees-stx),
    nano: (var-get protocol-fees-nano)
  }))

(define-read-only (get-total-collateral-locked)
  (ok (var-get total-collateral-locked)))

(define-read-only (get-oracle-authority)
  (ok (var-get oracle-authority)))

(define-read-only (get-treasury)
  (ok (var-get treasury)))

;; Return a user's CDP position details
(define-read-only (get-position (user principal))
  (ok (default-to
    { collateral-stx: u0, debt-nano: u0, opened-at: u0 }
    (map-get? positions user)
  )))

;; Calculate the current collateral ratio for a user (in PRECISION units)
;; Returns u0 if position does not exist or has no debt
(define-read-only (get-collateral-ratio (user principal))
  (let (
    (position (default-to
      { collateral-stx: u0, debt-nano: u0, opened-at: u0 }
      (map-get? positions user)))
    (price (var-get oracle-price))
  )
    (if (or (is-eq (get debt-nano position) u0) (is-eq price u0))
      (ok u0)
      (let (
        ;; collateral value = collateral-stx * PRECISION (already in STX units)
        ;; debt value = debt-nano * price (converts NANO -> STX via oracle)
        ;; ratio = (collateral * PRECISION) / (debt * price / PRECISION)
        (collateral-scaled (* (get collateral-stx position) PRECISION))
        (debt-scaled       (* (get debt-nano position) price))
      )
        (ok (/ (* collateral-scaled PRECISION) debt-scaled))
      )
    )
  ))

;; Check if a position is undercollateralized (eligible for liquidation)
(define-read-only (is-liquidatable (user principal))
  (let (
    (ratio-result (unwrap-panic (get-collateral-ratio user)))
  )
    (if (is-eq ratio-result u0)
      false
      (< ratio-result LIQUIDATION-RATIO)
    )
  ))

;; Calculate how many NANO tokens can be minted for a given STX collateral amount
;; using the current oracle price and minimum collateral ratio
(define-read-only (calc-max-mintable (collateral-stx uint))
  (let (
    (price (var-get oracle-price))
  )
    (if (is-eq price u0)
      (ok u0)
      ;; max-nano = (collateral * PRECISION^2) / (MIN_RATIO * price)
      (ok (/ (* (* collateral-stx PRECISION) PRECISION)
             (* MIN-COLLATERAL-RATIO price)))
    )
  ))

;; Calculate the STX value of a given amount of NANO at current oracle price
(define-read-only (calc-nano-to-stx (nano-amount uint))
  (let (
    (price (var-get oracle-price))
  )
    (if (is-eq price u0)
      (ok u0)
      (ok (* nano-amount price))
    )
  ))

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

;; Assert the contract is not paused
(define-private (assert-not-paused)
  (if (var-get contract-paused)
    ERR-PAUSED
    (ok true)))

;; Assert caller is CONTRACT-OWNER
(define-private (assert-owner)
  (if (is-eq tx-sender CONTRACT-OWNER)
    (ok true)
    ERR-NOT-AUTHORIZED))

;; Assert oracle price is fresh (updated within ORACLE-STALENESS-LIMIT blocks)
(define-private (assert-oracle-fresh)
  (if (> (- stacks-block-height (var-get oracle-last-update)) ORACLE-STALENESS-LIMIT)
    ERR-ORACLE-STALE
    (ok true)))

;; Credit NANO balance to a principal
(define-private (credit-balance (to principal) (amount uint))
  (let (
    (current (default-to u0 (map-get? balances to)))
  )
    (map-set balances to (+ current amount))
    (if true (ok true) ERR-TRANSFER-FAILED)
  ))

;; Debit NANO balance from a principal, returning error if insufficient
(define-private (debit-balance (from principal) (amount uint))
  (let (
    (current (default-to u0 (map-get? balances from)))
  )
    (if (< current amount)
      ERR-INSUFFICIENT-BALANCE
      (begin
        (map-set balances from (- current amount))
        (ok true)
      )
    )
  ))

;; Compute fee amount given a base amount and fee rate (in PRECISION units)
(define-private (calc-fee (amount uint) (fee-rate uint))
  (/ (* amount fee-rate) PRECISION))

;; ============================================================
;; INITIALIZATION
;; ============================================================

;; Initialize the contract with an initial oracle price.
;; Can only be called once by the contract owner.
(define-public (initialize (initial-price uint))
  (begin
    (try! (assert-owner))
    (asserts! (not (var-get initialized)) ERR-ALREADY-INITIALIZED)
    (asserts! (> initial-price u0) ERR-INVALID-PRICE)
    (var-set oracle-price initial-price)
    (var-set oracle-last-update stacks-block-height)
    (var-set initialized true)
    (print { event: "initialized", price: initial-price, block: stacks-block-height })
    (ok true)
  ))

;; ============================================================
;; ORACLE
;; ============================================================

;; Push a new price update. Only oracle-authority can call this.
(define-public (update-oracle-price (new-price uint))
  (begin
    (asserts! (is-eq tx-sender (var-get oracle-authority)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-price u0) ERR-INVALID-PRICE)
    (var-set oracle-price new-price)
    (var-set oracle-last-update stacks-block-height)
    (print { event: "oracle-updated", price: new-price, block: stacks-block-height })
    (ok true)
  ))

;; ============================================================
;; CORE CDP OPERATIONS
;; ============================================================

;; Open or add to a CDP by depositing STX collateral and minting NANO.
;; collateral-stx : amount of uSTX to lock as collateral
;; nano-to-mint   : gross amount of uNANO to mint (fee deducted from this)
(define-public (deposit-and-mint (collateral-stx uint) (nano-to-mint uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (var-get initialized) ERR-NOT-INITIALIZED)
    (try! (assert-oracle-fresh))
    (asserts! (> collateral-stx u0) ERR-ZERO-AMOUNT)
    (asserts! (> nano-to-mint u0) ERR-ZERO-AMOUNT)

    (let (
      (price          (var-get oracle-price))
      (existing       (default-to
                        { collateral-stx: u0, debt-nano: u0, opened-at: u0 }
                        (map-get? positions tx-sender)))
      (new-collateral (+ (get collateral-stx existing) collateral-stx))
      (new-debt       (+ (get debt-nano existing) nano-to-mint))
      (fee-amount     (calc-fee nano-to-mint (var-get mint-fee)))
      (net-nano       (- nano-to-mint fee-amount))
    )
      ;; Check debt ceiling against gross mint amount
      (asserts! (<= (+ (var-get total-supply) nano-to-mint) (var-get debt-ceiling))
                ERR-ABOVE-DEBT-CEILING)

      ;; Verify collateral ratio >= MIN after this operation
      ;; ratio = (new-collateral * PRECISION^2) / (new-debt * price) >= MIN-COLLATERAL-RATIO
      (asserts!
        (>= (/ (* (* new-collateral PRECISION) PRECISION) (* new-debt price))
            MIN-COLLATERAL-RATIO)
        ERR-INSUFFICIENT-COLLATERAL)

      ;; Transfer STX collateral from user to this contract
      (try! (stx-transfer? collateral-stx tx-sender (as-contract tx-sender)))

      ;; Update or create CDP position
      (map-set positions tx-sender {
        collateral-stx: new-collateral,
        debt-nano:      new-debt,
        opened-at:      (if (is-eq (get opened-at existing) u0)
                          stacks-block-height
                          (get opened-at existing))
      })

      ;; Update global collateral counter
      (var-set total-collateral-locked (+ (var-get total-collateral-locked) collateral-stx))

      ;; Mint net NANO to user; accumulate fee as protocol revenue
      (try! (credit-balance tx-sender net-nano))
      (var-set protocol-fees-nano (+ (var-get protocol-fees-nano) fee-amount))
      (var-set total-supply (+ (var-get total-supply) nano-to-mint))

      (print {
        event:          "deposit-and-mint",
        user:           tx-sender,
        collateral-stx: collateral-stx,
        nano-minted:    net-nano,
        fee-nano:       fee-amount,
        new-collateral: new-collateral,
        new-debt:       new-debt
      })
      (ok net-nano)
    )
  ))

;; Burn NANO tokens to reduce debt and optionally withdraw freed collateral.
;; nano-to-burn    : gross amount of uNANO to burn (burn fee is deducted)
;; stx-to-withdraw : amount of uSTX to retrieve (0 = leave in position)
(define-public (burn-and-withdraw (nano-to-burn uint) (stx-to-withdraw uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (var-get initialized) ERR-NOT-INITIALIZED)
    (try! (assert-oracle-fresh))
    (asserts! (> nano-to-burn u0) ERR-ZERO-AMOUNT)

    (let (
      (position      (unwrap! (map-get? positions tx-sender) ERR-POSITION-NOT-FOUND))
      (price         (var-get oracle-price))
      (fee-amount    (calc-fee nano-to-burn (var-get burn-fee)))
      (debt-reduction (- nano-to-burn fee-amount))
    )
      ;; Caller must hold enough NANO (gross amount including fee)
      (asserts! (<= nano-to-burn (default-to u0 (map-get? balances tx-sender)))
                ERR-INSUFFICIENT-BALANCE)
      ;; Debt reduction cannot exceed current debt
      (asserts! (<= debt-reduction (get debt-nano position)) ERR-INSUFFICIENT-BALANCE)
      ;; Cannot withdraw more collateral than deposited
      (asserts! (<= stx-to-withdraw (get collateral-stx position)) ERR-INSUFFICIENT-COLLATERAL)

      (let (
        (caller         tx-sender)
        (new-debt       (- (get debt-nano position) debt-reduction))
        (new-collateral (- (get collateral-stx position) stx-to-withdraw))
      )
        ;; If debt remains, verify the resulting collateral ratio is still healthy
        (asserts!
          (or
            (is-eq new-debt u0)
            (>= (/ (* (* new-collateral PRECISION) PRECISION) (* new-debt price))
                MIN-COLLATERAL-RATIO)
          )
          ERR-BELOW-MIN-RATIO)

        ;; Debit gross NANO from caller balance
        (try! (debit-balance tx-sender nano-to-burn))

        ;; Burn fee stays as protocol NANO revenue; only net is subtracted from supply
        (var-set protocol-fees-nano (+ (var-get protocol-fees-nano) fee-amount))
        (var-set total-supply (- (var-get total-supply) debt-reduction))

        ;; Update or close the CDP
        (if (and (is-eq new-debt u0) (is-eq stx-to-withdraw (get collateral-stx position)))
          (map-delete positions tx-sender)
          (map-set positions tx-sender {
            collateral-stx: new-collateral,
            debt-nano:      new-debt,
            opened-at:      (get opened-at position)
          })
        )

        ;; Return collateral STX to caller if requested
        (if (> stx-to-withdraw u0)
          (begin
            (var-set total-collateral-locked (- (var-get total-collateral-locked) stx-to-withdraw))
            (try! (as-contract (stx-transfer? stx-to-withdraw tx-sender caller)))
          )
          true
        )

        (print {
          event:          "burn-and-withdraw",
          user:           tx-sender,
          nano-burned:    debt-reduction,
          fee-nano:       fee-amount,
          stx-withdrawn:  stx-to-withdraw,
          new-debt:       new-debt,
          new-collateral: new-collateral
        })
        (ok debt-reduction)
      )
    )
  ))

;; Add STX collateral to an existing position without minting more NANO.
;; Useful for topping up a position that is approaching the liquidation ratio.
(define-public (add-collateral (collateral-stx uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (var-get initialized) ERR-NOT-INITIALIZED)
    (asserts! (> collateral-stx u0) ERR-ZERO-AMOUNT)

    (let (
      (position (unwrap! (map-get? positions tx-sender) ERR-POSITION-NOT-FOUND))
    )
      (try! (stx-transfer? collateral-stx tx-sender (as-contract tx-sender)))

      (map-set positions tx-sender {
        collateral-stx: (+ (get collateral-stx position) collateral-stx),
        debt-nano:      (get debt-nano position),
        opened-at:      (get opened-at position)
      })

      (var-set total-collateral-locked (+ (var-get total-collateral-locked) collateral-stx))

      (print {
        event:          "add-collateral",
        user:           tx-sender,
        collateral-stx: collateral-stx
      })
      (ok true)
    )
  ))

;; ============================================================
;; LIQUIDATION
;; ============================================================

;; Liquidate an undercollateralized position.
;; The liquidator repays up to the full NANO debt and receives
;; the equivalent STX collateral plus a LIQUIDATION-BONUS.
;; user         : owner of the position to liquidate
;; nano-to-repay: amount of uNANO the liquidator will burn
(define-public (liquidate (user principal) (nano-to-repay uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (var-get initialized) ERR-NOT-INITIALIZED)
    (try! (assert-oracle-fresh))
    (asserts! (not (is-eq user tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> nano-to-repay u0) ERR-ZERO-AMOUNT)

    ;; Verify the position is eligible for liquidation
    (asserts! (is-liquidatable user) ERR-LIQUIDATION-NOT-ALLOWED)

    (let (
      (caller       tx-sender)
      (position     (unwrap! (map-get? positions user) ERR-POSITION-NOT-FOUND))
      (price        (var-get oracle-price))
      ;; Clamp repayment to the actual debt outstanding
      (repay-amount (if (> nano-to-repay (get debt-nano position))
                      (get debt-nano position)
                      nano-to-repay))
      ;; STX value of the NANO being repaid
      (repay-stx-value (* repay-amount price))
      ;; Bonus = value * LIQUIDATION_BONUS / PRECISION
      (bonus-stx       (/ (* repay-stx-value LIQUIDATION-BONUS) PRECISION))
      (stx-to-seize    (+ repay-stx-value bonus-stx))
      ;; Cannot seize more than the available collateral
      (actual-seized   (if (> stx-to-seize (get collateral-stx position))
                          (get collateral-stx position)
                          stx-to-seize))
      (remaining-collateral (- (get collateral-stx position) actual-seized))
      (remaining-debt       (- (get debt-nano position) repay-amount))
    )
      ;; Liquidator must hold enough NANO
      (asserts! (<= repay-amount (default-to u0 (map-get? balances tx-sender)))
                ERR-INSUFFICIENT-BALANCE)

      ;; Burn the liquidator's NANO
      (try! (debit-balance tx-sender repay-amount))
      (var-set total-supply (- (var-get total-supply) repay-amount))

      ;; Update or close the liquidated position
      (if (or (is-eq remaining-debt u0) (is-eq remaining-collateral u0))
        (map-delete positions user)
        (map-set positions user {
          collateral-stx: remaining-collateral,
          debt-nano:      remaining-debt,
          opened-at:      (get opened-at position)
        })
      )

      ;; Transfer seized collateral to the liquidator
      (var-set total-collateral-locked (- (var-get total-collateral-locked) actual-seized))
      (try! (as-contract (stx-transfer? actual-seized tx-sender caller)))

      (print {
        event:                "liquidation",
        liquidator:           tx-sender,
        user:                 user,
        nano-repaid:          repay-amount,
        stx-seized:           actual-seized,
        remaining-debt:       remaining-debt,
        remaining-collateral: remaining-collateral
      })
      (ok { nano-repaid: repay-amount, stx-seized: actual-seized })
    )
  ))

;; ============================================================
;; TOKEN TRANSFERS (SIP-010 style)
;; ============================================================

;; Transfer NANO tokens from sender to recipient
(define-public (transfer
    (amount    uint)
    (sender    principal)
    (recipient principal)
    (memo      (optional (buff 34))))
  (begin
    (try! (assert-not-paused))
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO-AMOUNT)
    (asserts! (not (is-eq sender recipient)) ERR-INVALID-PARAMETER)
    (try! (debit-balance sender amount))
    (try! (credit-balance recipient amount))
    (match memo m (begin (print m) true) true)
    (print { event: "transfer", sender: sender, recipient: recipient, amount: amount })
    (ok true)
  ))

;; Approve a spender to transfer NANO on behalf of the caller
(define-public (approve (spender principal) (amount uint))
  (begin
    (asserts! (not (is-eq tx-sender spender)) ERR-INVALID-PARAMETER)
    (map-set allowances { owner: tx-sender, spender: spender } amount)
    (print { event: "approve", owner: tx-sender, spender: spender, amount: amount })
    (ok true)
  ))

;; Transfer NANO on behalf of owner using a pre-approved allowance
(define-public (transfer-from
    (amount    uint)
    (owner     principal)
    (recipient principal)
    (memo      (optional (buff 34))))
  (begin
    (try! (assert-not-paused))
    (asserts! (> amount u0) ERR-ZERO-AMOUNT)
    (asserts! (not (is-eq owner recipient)) ERR-INVALID-PARAMETER)
    (let (
      (current-allowance (default-to u0
        (map-get? allowances { owner: owner, spender: tx-sender })))
    )
      (asserts! (>= current-allowance amount) ERR-INSUFFICIENT-BALANCE)
      (map-set allowances
        { owner: owner, spender: tx-sender }
        (- current-allowance amount))
      (try! (debit-balance owner amount))
      (try! (credit-balance recipient amount))
      (match memo m (begin (print m) true) true)
      (print {
        event:     "transfer-from",
        owner:     owner,
        spender:   tx-sender,
        recipient: recipient,
        amount:    amount
      })
      (ok true)
    )
  ))

;; ============================================================
;; ADMIN / GOVERNANCE
;; ============================================================

;; Pause or unpause the contract (only CONTRACT-OWNER)
(define-public (set-paused (paused bool))
  (begin
    (try! (assert-owner))
    (var-set contract-paused paused)
    (print { event: "pause-updated", paused: paused })
    (ok true)
  ))

;; Update the oracle authority address (only CONTRACT-OWNER)
(define-public (set-oracle-authority (new-authority principal))
  (begin
    (try! (assert-owner))
    (var-set oracle-authority new-authority)
    (print { event: "oracle-authority-updated", authority: new-authority })
    (ok true)
  ))

;; Update the treasury address (only CONTRACT-OWNER)
(define-public (set-treasury (new-treasury principal))
  (begin
    (try! (assert-owner))
    (var-set treasury new-treasury)
    (print { event: "treasury-updated", treasury: new-treasury })
    (ok true)
  ))

;; Update the global debt ceiling (only CONTRACT-OWNER)
(define-public (set-debt-ceiling (new-ceiling uint))
  (begin
    (try! (assert-owner))
    (asserts! (> new-ceiling u0) ERR-INVALID-PARAMETER)
    (var-set debt-ceiling new-ceiling)
    (print { event: "debt-ceiling-updated", ceiling: new-ceiling })
    (ok true)
  ))

;; Update the mint fee - capped at MAX-MINT-FEE (only CONTRACT-OWNER)
(define-public (set-mint-fee (new-fee uint))
  (begin
    (try! (assert-owner))
    (asserts! (<= new-fee MAX-MINT-FEE) ERR-FEE-TOO-HIGH)
    (var-set mint-fee new-fee)
    (print { event: "mint-fee-updated", fee: new-fee })
    (ok true)
  ))

;; Update the burn fee - capped at MAX-BURN-FEE (only CONTRACT-OWNER)
(define-public (set-burn-fee (new-fee uint))
  (begin
    (try! (assert-owner))
    (asserts! (<= new-fee MAX-BURN-FEE) ERR-FEE-TOO-HIGH)
    (var-set burn-fee new-fee)
    (print { event: "burn-fee-updated", fee: new-fee })
    (ok true)
  ))

;; Withdraw accumulated protocol fees to the treasury.
;; Transfers both STX and NANO fee balances in a single call.
(define-public (withdraw-protocol-fees)
  (begin
    (try! (assert-owner))
    (let (
      (stx-fees  (var-get protocol-fees-stx))
      (nano-fees (var-get protocol-fees-nano))
      (dest      (var-get treasury))
    )
      ;; Flush STX fees if any
      (if (> stx-fees u0)
        (begin
          (var-set protocol-fees-stx u0)
          (var-set total-collateral-locked (- (var-get total-collateral-locked) stx-fees))
          (try! (as-contract (stx-transfer? stx-fees tx-sender dest)))
        )
        true
      )
      ;; Credit NANO fees to treasury balance
      (if (> nano-fees u0)
        (begin
          (var-set protocol-fees-nano u0)
          (try! (credit-balance dest nano-fees))
        )
        true
      )
      (print { event: "fees-withdrawn", stx: stx-fees, nano: nano-fees, to: dest })
      (ok { stx: stx-fees, nano: nano-fees })
    )
  ))
