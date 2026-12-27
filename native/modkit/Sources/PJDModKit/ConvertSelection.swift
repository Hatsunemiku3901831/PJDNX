import Foundation

extension SongConversion {
    package func convert(media: URL, movies: URL, out: URL) throws -> JSON {
        let directory = media.appendingPathComponent(item.pid)
        let movie = directory.appendingPathComponent("movie.mp4")
        let cached = directory.appendingPathComponent("report.json")
        if (try? cached.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let report = try JSON.read(cached.path)
            if try report.get("end_ticks")?.matches(.int(end)) == true,
               try report.get("cover_sha256")?.matches(.string(digest(cover.path))) == true,
               try report.get("ogg_sha256")?.matches(.string(digest(audio.path))) == true,
               (try? movie.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
               try report.get("movie_sha256")?.matches(.string(digest(movie.path))) == true {
                return try convert(movie: movie, report: report, out: out)
            }
        }
        let fresh = movies.appendingPathComponent(item.pid)
        let report = try prepareMovie(cover, ogg: audio, endTicks: end, out: fresh, repeatStill: true)
        return try convert(movie: fresh.appendingPathComponent("movie.mp4"), report: report, out: out)
    }
}
