import Foundation

actor BackgroundJobQueue {
    static let shared = BackgroundJobQueue()
    
    private var jobs: [BackgroundJob] = []
    private var isProcessing = false
    private let maxConcurrentJobs = 2
    
    enum BackgroundJob: Sendable {
        case generateEmbeddings(taskId: UUID, texts: [String])
        case indexFiles(taskId: UUID, urls: [URL])
        case syncGoogleChanges
        case cleanupOldMemories(olderThan: Date)
        
        var priority: Int {
            switch self {
            case .cleanupOldMemories: return 0
            case .generateEmbeddings: return 1
            case .indexFiles: return 2
            case .syncGoogleChanges: return 3
            }
        }
    }
    
    private init() {}
    
    func enqueue(_ job: BackgroundJob) {
        jobs.append(job)
        jobs.sort { $0.priority < $1.priority }
        
        Task {
            await processJobs()
        }
    }
    
    func enqueueBatch(_ jobs: [BackgroundJob]) {
        self.jobs.append(contentsOf: jobs)
        self.jobs.sort { $0.priority < $1.priority }
        
        Task {
            await processJobs()
        }
    }
    
    private func processJobs() async {
        guard !isProcessing else { return }
        isProcessing = true
        
        while !jobs.isEmpty {
            let job = jobs.removeFirst()
            await processJob(job)
        }
        
        isProcessing = false
    }
    
    private func processJob(_ job: BackgroundJob) async {
        switch job {
        case .generateEmbeddings(let taskId, let texts):
            await processEmbeddings(taskId: taskId, texts: texts)
        case .indexFiles(let taskId, let urls):
            await processFileIndexing(taskId: taskId, urls: urls)
        case .syncGoogleChanges:
            await processGoogleSync()
        case .cleanupOldMemories(let date):
            await processCleanup(date: date)
        }
    }
    
    private func processEmbeddings(taskId: UUID, texts: [String]) async {
        Logger.tools.info("Processing embedding generation for task \(taskId)")
    }
    
    private func processFileIndexing(taskId: UUID, urls: [URL]) async {
        Logger.tools.info("Processing file indexing for task \(taskId), \(urls.count) files")
    }
    
    private func processGoogleSync() async {
        Logger.tools.info("Processing Google sync")
    }
    
    private func processCleanup(date: Date) async {
        Logger.tools.info("Processing memory cleanup older than \(date)")
    }
    
    func getPendingJobCount() -> Int {
        return jobs.count
    }
    
    func clearAll() {
        jobs.removeAll()
    }
}
