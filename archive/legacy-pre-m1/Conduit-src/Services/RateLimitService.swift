import Foundation

actor RateLimitService {
    enum RateLimitTier {
        case perSecond(limit: Int)
        case perMinute(limit: Int)
        case perDay(limit: Int)
        
        var windowSeconds: Double {
            switch self {
            case .perSecond: return 1.0
            case .perMinute: return 60.0
            case .perDay: return 86400.0
            }
        }
    }
    
    struct TokenBucket {
        var tokens: Int
        var lastRefill: Date
        let capacity: Int
        let refillRate: Double
    }
    
    private var buckets: [String: TokenBucket] = [:]
    private var backoffState: [String: BackoffState] = [:]
    
    struct BackoffState {
        var consecutiveFailures: Int = 0
        var nextRetryDate: Date = Date.distantPast
        let maxRetries: Int = 5
        let baseDelay: TimeInterval = 1.0
        let maxDelay: TimeInterval = 300.0
    }
    
    func acquire(key: String, tier: RateLimitTier) async -> Bool {
        let limit: Int
        let refillRate: Double
        
        switch tier {
        case .perSecond(let l): limit = l; refillRate = Double(l)
        case .perMinute(let l): limit = l; refillRate = Double(l) / 60.0
        case .perDay(let l): limit = l; refillRate = Double(l) / 86400.0
        }
        
        let now = Date()
        
        if var bucket = buckets[key] {
            let elapsed = now.timeIntervalSince(bucket.lastRefill)
            
            if elapsed >= tier.windowSeconds {
                bucket.tokens = limit
                bucket.lastRefill = now
            } else {
                let tokensToAdd = Int(elapsed * bucket.refillRate)
                bucket.tokens = min(bucket.capacity, bucket.tokens + tokensToAdd)
                bucket.lastRefill = now
            }
            
            if bucket.tokens > 0 {
                bucket.tokens -= 1
                buckets[key] = bucket
                return true
            } else {
                buckets[key] = bucket
                return false
            }
        } else {
            buckets[key] = TokenBucket(
                tokens: limit - 1,
                lastRefill: now,
                capacity: limit,
                refillRate: refillRate
            )
            return true
        }
    }
    
    func recordSuccess(key: String) {
        backoffState[key]?.consecutiveFailures = 0
    }
    
    func recordFailure(key: String) -> TimeInterval? {
        if backoffState[key] == nil {
            backoffState[key] = BackoffState()
        }
        
        guard var state = backoffState[key] else { return nil }
        
        state.consecutiveFailures += 1
        
        if state.consecutiveFailures > state.maxRetries {
            return nil
        }
        
        let delay = min(state.maxDelay, state.baseDelay * pow(2.0, Double(state.consecutiveFailures - 1)))
        state.nextRetryDate = Date().addingTimeInterval(delay)
        backoffState[key] = state
        
        return delay
    }
    
    func getBackoffDelay(for key: String) -> TimeInterval? {
        guard let state = backoffState[key], state.consecutiveFailures > 0 else { return nil }
        if Date() < state.nextRetryDate {
            return state.nextRetryDate.timeIntervalSinceNow
        }
        return nil
    }
    
    func shouldRetry(key: String) -> Bool {
        guard let state = backoffState[key], state.consecutiveFailures > 0 else { return true }
        if Date() < state.nextRetryDate {
            return false
        }
        return true
    }
}