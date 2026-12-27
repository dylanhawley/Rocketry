import Header from "./components/header"
import Hero from "./components/hero"
import GoodToWatch from "./components/good-to-watch"
import LaunchPath from "./components/launch-path"
import Features from "./components/features"
import Liftoff from "./components/liftoff"
import Footer from "./components/footer"

export default function Home() {
  return (
    <div className="dusk-sky overflow-x-clip">
      <Header />
      <main>
        <Hero />
        <GoodToWatch />
        <LaunchPath />
        <Features />
        <Liftoff />
      </main>
      <Footer />
    </div>
  )
}
