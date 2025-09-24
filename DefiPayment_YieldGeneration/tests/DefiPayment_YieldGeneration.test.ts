import { describe, it, expect, beforeEach } from 'vitest';
import { Clarinet, Tx, Chain, Account, types } from '@hirosystems/clarinet-js';

describe('DeFi Payment Gateway Tests', () => {
  let chain;
  let accounts;
  let contractName = 'DefiPayment_YieldGeneration';

  beforeEach(async () => {
    const clarinet = await Clarinet.new();
    chain = clarinet.chain;
    accounts = clarinet.accounts;
  });

  describe('Core Deposit & Balance Functions', () => {
    it('should allow users to deposit funds', () => {
      const wallet1 = accounts.get('wallet_1');
      const depositAmount = 1000;

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'deposit-funds',
          [types.uint(depositAmount)],
          wallet1.address
        )
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toEqual(`(ok u${depositAmount})`);

      // Check user balance
      let balanceResult = chain.callReadOnlyFn(
        contractName,
        'get-user-balance',
        [types.principal(wallet1.address)],
        wallet1.address
      );
      expect(balanceResult.result).toEqual(`u${depositAmount}`);
    });

    it('should reject zero amount deposits', () => {
      const wallet1 = accounts.get('wallet_1');

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'deposit-funds',
          [types.uint(0)],
          wallet1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(err u103)'); // ERR-INVALID-AMOUNT
    });

    it('should track total locked funds correctly', () => {
      const wallet1 = accounts.get('wallet_1');
      const wallet2 = accounts.get('wallet_2');
      const amount1 = 500;
      const amount2 = 750;

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'deposit-funds',
          [types.uint(amount1)],
          wallet1.address
        ),
        Tx.contractCall(
          contractName,
          'deposit-funds',
          [types.uint(amount2)],
          wallet2.address
        )
      ]);

      // Check total locked funds
      let totalResult = chain.callReadOnlyFn(
        contractName,
        'get-total-locked-funds',
        [],
        wallet1.address
      );
      expect(totalResult.result).toEqual(`u${amount1 + amount2}`);
    });
  });

  describe('Payment Request System', () => {
    it('should create payment requests successfully', () => {
      const wallet1 = accounts.get('wallet_1');
      const wallet2 = accounts.get('wallet_2');
      const depositAmount = 1000;
      const paymentAmount = 500;

      // First deposit funds
      let depositBlock = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'deposit-funds',
          [types.uint(depositAmount)],
          wallet1.address
        )
      ]);

      // Create payment request
      let paymentBlock = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'create-payment-request',
          [
            types.principal(wallet2.address),
            types.uint(paymentAmount),
            types.ascii('Test payment')
          ],
          wallet1.address
        )
      ]);

      expect(paymentBlock.receipts[0].result).toEqual('(ok u1)'); // First payment ID

      // Check payment details
      let paymentDetails = chain.callReadOnlyFn(
        contractName,
        'get-payment-details',
        [types.uint(1)],
        wallet1.address
      );

      expect(paymentDetails.result).toContain(wallet1.address);
      expect(paymentDetails.result).toContain(wallet2.address);
      expect(paymentDetails.result).toContain(`u${paymentAmount}`);
    });

    it('should reject payment requests with insufficient balance', () => {
      const wallet1 = accounts.get('wallet_1');
      const wallet2 = accounts.get('wallet_2');
      const paymentAmount = 1000;

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'create-payment-request',
          [
            types.principal(wallet2.address),
            types.uint(paymentAmount),
            types.ascii('Test payment')
          ],
          wallet1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(err u102)'); // ERR-INSUFFICIENT-BALANCE
    });

    it('should process payments correctly with fees', () => {
      const wallet1 = accounts.get('wallet_1');
      const wallet2 = accounts.get('wallet_2');
      const depositAmount = 1000;
      const paymentAmount = 500;

      // Setup: deposit funds and create payment request
      let setupBlock = chain.mineBlock([
        Tx.contractCall(contractName, 'deposit-funds', [types.uint(depositAmount)], wallet1.address),
        Tx.contractCall(
          contractName,
          'create-payment-request',
          [types.principal(wallet2.address), types.uint(paymentAmount), types.ascii('Test')],
          wallet1.address
        )
      ]);

      // Process the payment
      let processBlock = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'process-payment',
          [types.uint(1)],
          wallet1.address
        )
      ]);

      // Should succeed and return net amount (after 1% protocol fee)
      const expectedNetAmount = paymentAmount - Math.floor(paymentAmount * 100 / 10000);
      expect(processBlock.receipts[0].result).toEqual(`(ok u${expectedNetAmount})`);

      // Check balances after payment
      let wallet1Balance = chain.callReadOnlyFn(
        contractName,
        'get-user-balance',
        [types.principal(wallet1.address)],
        wallet1.address
      );
      let wallet2Balance = chain.callReadOnlyFn(
        contractName,
        'get-user-balance',
        [types.principal(wallet2.address)],
        wallet1.address
      );

      expect(wallet1Balance.result).toEqual(`u${depositAmount - paymentAmount}`);
      expect(wallet2Balance.result).toEqual(`u${expectedNetAmount}`);
    });
  });

  describe('Yield Pool System', () => {
    it('should allow owner to initialize default pools', () => {
      const deployer = accounts.get('deployer');

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'initialize-default-pools',
          [],
          deployer.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(ok true)');

      // Check if pools were created
      let stablePool = chain.callReadOnlyFn(
        contractName,
        'get-pool-info',
        [types.ascii('stable-yield')],
        deployer.address
      );
      
      expect(stablePool.result).toContain('total-deposited: u0');
      expect(stablePool.result).toContain('yield-rate: u300');
      expect(stablePool.result).toContain('is-active: true');
    });

    it('should allow deposits to yield pools', () => {
      const deployer = accounts.get('deployer');
      const wallet1 = accounts.get('wallet_1');
      const depositAmount = 2000;
      const poolDeposit = 1000;

      // Setup: initialize pools and deposit funds
      let setupBlock = chain.mineBlock([
        Tx.contractCall(contractName, 'initialize-default-pools', [], deployer.address),
        Tx.contractCall(contractName, 'deposit-funds', [types.uint(depositAmount)], wallet1.address)
      ]);

      // Deposit to stable yield pool
      let poolDepositBlock = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'deposit-to-pool',
          [types.ascii('stable-yield'), types.uint(poolDeposit)],
          wallet1.address
        )
      ]);

      expect(poolDepositBlock.receipts[0].result).toEqual(`(ok u${poolDeposit})`);

      // Check user balance decreased
      let userBalance = chain.callReadOnlyFn(
        contractName,
        'get-user-balance',
        [types.principal(wallet1.address)],
        wallet1.address
      );
      expect(userBalance.result).toEqual(`u${depositAmount - poolDeposit}`);

      // Check pool deposit record
      let depositRecord = chain.callReadOnlyFn(
        contractName,
        'get-user-pool-deposit',
        [types.principal(wallet1.address), types.ascii('stable-yield')],
        wallet1.address
      );
      expect(depositRecord.result).toContain(`amount: u${poolDeposit}`);
    });
  });

  describe('Merchant System', () => {
    it('should allow merchant registration', () => {
      const wallet1 = accounts.get('wallet_1');
      const feeRate = 250; // 2.5%

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-merchant',
          [types.uint(feeRate), types.bool(false)],
          wallet1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(ok true)');

      // Check merchant settings
      let merchantSettings = chain.callReadOnlyFn(
        contractName,
        'get-merchant-settings',
        [types.principal(wallet1.address)],
        wallet1.address
      );

      expect(merchantSettings.result).toContain('is-active: true');
      expect(merchantSettings.result).toContain(`fee-rate: u${feeRate}`);
    });

    it('should reject high merchant fees', () => {
      const wallet1 = accounts.get('wallet_1');
      const highFeeRate = 1500; // 15% - too high

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-merchant',
          [types.uint(highFeeRate), types.bool(false)],
          wallet1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(err u103)'); // ERR-INVALID-AMOUNT
    });
  });

  describe('Withdrawal System', () => {
    it('should allow fund withdrawals', () => {
      const wallet1 = accounts.get('wallet_1');
      const depositAmount = 1000;
      const withdrawAmount = 300;

      // Setup: deposit funds
      let depositBlock = chain.mineBlock([
        Tx.contractCall(contractName, 'deposit-funds', [types.uint(depositAmount)], wallet1.address)
      ]);

      // Withdraw funds
      let withdrawBlock = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'withdraw-funds',
          [types.uint(withdrawAmount)],
          wallet1.address
        )
      ]);

      expect(withdrawBlock.receipts[0].result).toEqual(`(ok u${withdrawAmount})`);

      // Check remaining balance
      let balance = chain.callReadOnlyFn(
        contractName,
        'get-user-balance',
        [types.principal(wallet1.address)],
        wallet1.address
      );
      expect(balance.result).toEqual(`u${depositAmount - withdrawAmount}`);
    });

    it('should reject withdrawals exceeding balance', () => {
      const wallet1 = accounts.get('wallet_1');
      const withdrawAmount = 1000;

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'withdraw-funds',
          [types.uint(withdrawAmount)],
          wallet1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(err u102)'); // ERR-INSUFFICIENT-BALANCE
    });
  });

  describe('Admin Functions', () => {
    it('should allow owner to set yield rate', () => {
      const deployer = accounts.get('deployer');
      const newYieldRate = 750; // 7.5%

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'set-yield-rate',
          [types.uint(newYieldRate)],
          deployer.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(`(ok u${newYieldRate})`);

      // Verify the change
      let currentRate = chain.callReadOnlyFn(
        contractName,
        'get-yield-rate',
        [],
        deployer.address
      );
      expect(currentRate.result).toEqual(`u${newYieldRate}`);
    });

    it('should reject non-owner admin calls', () => {
      const wallet1 = accounts.get('wallet_1');
      const newYieldRate = 750;

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'set-yield-rate',
          [types.uint(newYieldRate)],
          wallet1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(err u100)'); // ERR-OWNER-ONLY
    });

    it('should toggle emergency shutdown', () => {
      const deployer = accounts.get('deployer');

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'toggle-emergency-shutdown',
          [],
          deployer.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(ok true)');

      // Check emergency status
      let status = chain.callReadOnlyFn(
        contractName,
        'get-emergency-status',
        [],
        deployer.address
      );
      expect(status.result).toEqual('true');
    });
  });

  describe('Error Handling', () => {
    it('should handle invalid payment processing', () => {
      const wallet1 = accounts.get('wallet_1');

      let block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'process-payment',
          [types.uint(999)], // Non-existent payment ID
          wallet1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual('(err u104)'); // ERR-PAYMENT-NOT-FOUND
    });

    it('should prevent self-payments', () => {
      const wallet1 = accounts.get('wallet_1');
      const depositAmount = 1000;

      // Setup: deposit funds
      let depositBlock = chain.mineBlock([
        Tx.contractCall(contractName, 'deposit-funds', [types.uint(depositAmount)], wallet1.address)
      ]);

      // Try to create payment to self
      let paymentBlock = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'create-payment-request',
          [types.principal(wallet1.address), types.uint(500), types.ascii('Self payment')],
          wallet1.address
        )
      ]);

      expect(paymentBlock.receipts[0].result).toEqual('(err u106)'); // ERR-INVALID-RECIPIENT
    });
  });
});