# TelePay: Telemedicine Payment Protocol 🏥

A comprehensive blockchain-based escrow system for secure telemedicine consultation payments built on the Stacks blockchain using Clarity smart contracts.

## Overview

TelePay is a decentralized smart contract system that provides secure, transparent, and automated payment processing for telemedicine consultations. The protocol uses an escrow mechanism to protect both patients and healthcare providers, ensuring payments are only released upon successful completion of consultations.

## Features

### Core Functionality
- **Escrow Protection**: Secure payment holding until consultation completion
- **Automated Releases**: Smart contract-based payment distribution
- **Dispute Resolution**: Built-in mechanism for handling payment disputes
- **Multi-party Verification**: Patient, doctor, and platform confirmation systems
- **Refund Management**: Automatic refunds for cancelled or failed consultations

### Smart Contract Components
1. **Payment Escrow Contract**: Manages consultation payment lifecycle
2. **Consultation Manager Contract**: Handles appointment scheduling and completion verification

## Technical Stack

- **Blockchain**: Stacks (STX)
- **Smart Contract Language**: Clarity
- **Development Tool**: Clarinet
- **Testing Framework**: Vitest

## Contract Architecture

### Payment Escrow (`payment-escrow.clar`)
- Handles secure payment deposits and releases
- Manages escrow states and transitions
- Processes refunds and dispute resolutions
- Tracks payment history and statistics

### Consultation Manager (`consultation-manager.clar`) 
- Manages consultation scheduling and lifecycle
- Verifies doctor credentials and availability
- Handles consultation completion confirmations
- Maintains appointment records and ratings

## Data Models

### Consultation Record
```clarity
{
  consultation-id: uint,
  patient: principal,
  doctor: principal,
  amount: uint,
  scheduled-time: uint,
  duration-minutes: uint,
  status: (string-ascii 20),
  created-at: uint,
  completed-at: (optional uint),
  payment-released: bool,
  platform-fee: uint
}
```

### Escrow Payment
```clarity
{
  payment-id: uint,
  consultation-id: uint,
  payer: principal,
  payee: principal,
  amount: uint,
  platform-fee: uint,
  status: (string-ascii 20),
  created-at: uint,
  released-at: (optional uint),
  refund-eligible: bool
}
```

## Security Features

- **Time-based Releases**: Automatic payment release after consultation window
- **Multi-signature Requirements**: Multiple confirmations for high-value transactions
- **Fraud Prevention**: Built-in checks for suspicious activity patterns
- **Access Controls**: Role-based permissions for different user types
- **Audit Trail**: Complete immutable history of all transactions

## Getting Started

### Prerequisites
- Node.js (v16+)
- Clarinet CLI
- Stacks Wallet

### Installation
```bash
# Clone the repository
git clone https://github.com/danielmayela88-dot/telepay.git
cd telepay

# Install dependencies
npm install

# Run contract checks
clarinet check

# Run tests
npm test
```

### Development
```bash
# Create new contract
clarinet contract new [contract-name]

# Check contract syntax
clarinet check

# Console for testing
clarinet console
```

## Usage Examples

### Schedule and Pay for Consultation
```clarity
(contract-call? .consultation-manager schedule-consultation
  'SP1234...  ;; doctor principal
  u500000     ;; amount in microSTX
  u1640995200 ;; scheduled timestamp
  u30)        ;; duration in minutes
```

### Complete Consultation and Release Payment
```clarity
(contract-call? .payment-escrow complete-and-release
  u1  ;; consultation-id
  u5) ;; patient rating (1-5 stars)
```

### Handle Dispute Resolution
```clarity
(contract-call? .payment-escrow resolve-dispute
  u1    ;; consultation-id
  true  ;; favor-patient (true) or favor-doctor (false)
  "Consultation not completed as scheduled")
```

## Payment Flow

1. **Consultation Booking**: Patient schedules consultation and deposits payment
2. **Escrow Holding**: Funds held securely in smart contract escrow
3. **Consultation Delivery**: Doctor provides telemedicine service
4. **Completion Verification**: Both parties confirm consultation completion
5. **Payment Release**: Funds automatically released to doctor minus platform fee
6. **Dispute Handling**: Optional dispute resolution if issues arise

## Fee Structure

- **Platform Fee**: 5% of consultation amount (configurable)
- **Dispute Fee**: 2% additional fee for dispute resolution services
- **Refund Processing**: No additional fees for legitimate refunds
- **Late Release**: No penalties for delayed payment releases

## Compliance & Regulations

This system is designed to support compliance with:
- HIPAA privacy requirements (off-chain data handling)
- Healthcare payment processing standards
- International telemedicine regulations
- Financial services compliance requirements

## Contributing

1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Run tests and ensure contracts pass `clarinet check`
5. Submit a pull request

## License

MIT License - see LICENSE file for details.

## Support

For issues, questions, or contributions, please visit our GitHub repository or contact the development team.

---

**⚠️ Important**: This system handles financial transactions. Always conduct thorough security audits before production deployment and ensure compliance with local healthcare and financial regulations.
