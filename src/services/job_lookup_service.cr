module JoobQUI
  # Service for finding job data by job ID (jid)
  # Refactored to use JobRepository pattern with caching
  class JobLookupService < BaseService
    def initialize(
      @repository : JobRepository = JobRepository.new,
      @cache_service : CacheService = CacheService.new,
    )
    end

    # Find job data by job ID (jid) across all possible locations
    def find_job_by_jid(jid : String) : String?
      job_data, _state = @repository.find_by_jid(jid)
      job_data
    end

    # Parse job data and return structured information with caching
    def get_job_info(jid : String) : Hash(String, JSON::Any)?
      # Try cache first
      if cached_info = @cache_service.get_cached_job_info(jid)
        Log.debug { "Cache hit for job info: #{jid}" }
        return cached_info
      end

      # Cache miss - fetch from repository
      Log.debug { "Cache miss for job info: #{jid}" }
      job_data, state = @repository.find_by_jid(jid)
      return nil unless job_data

      # Parse job data
      job_info = @repository.parse_job_data(job_data, state || "unknown")
      return nil unless job_info

      # Cache the result
      @cache_service.cache_job_info(jid, job_info)

      job_info
    end

    # Batch get job information with caching optimization
    def get_job_info_batch(jids : Array(String)) : Hash(String, Hash(String, JSON::Any))
      return {} of String => Hash(String, JSON::Any) if jids.empty?

      # Try to get as many as possible from cache first
      cached_results = @cache_service.get_cached_job_info_batch(jids)

      # Find which jobs are not cached
      uncached_jids = jids.reject { |jid| cached_results.has_key?(jid) }

      Log.debug { "Batch job lookup: #{cached_results.size} cached, #{uncached_jids.size} uncached" }

      # Fetch uncached jobs from repository
      uncached_results = {} of String => Hash(String, JSON::Any)

      if !uncached_jids.empty?
        # Process uncached jobs
        uncached_jids.each do |jid|
          if job_info = get_job_info(jid)
            uncached_results[jid] = job_info
          end
        end
      end

      # Combine cached and uncached results
      cached_results.merge(uncached_results)
    end
  end
end
