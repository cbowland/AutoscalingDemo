import os
import math
import random
from dotenv import load_dotenv
from locust import HttpUser, task, between, LoadTestShape

load_dotenv()


class ShopUser(HttpUser):
    """Simulates an e-commerce customer browsing, adding items, and checking out."""

    wait_time = between(1, 3)
    host = os.getenv("TARGET_HOST", "http://web-frontend:8080")

    def on_start(self):
        self.browse_products()

    @task(5)
    def browse_products(self):
        with self.client.get("/", catch_response=True) as resp:
            if resp.status_code == 200:
                resp.success()

    @task(3)
    def view_product(self):
        with self.client.get("/products", catch_response=True) as resp:
            if resp.status_code == 200:
                resp.success()

    @task(2)
    def add_to_cart(self):
        product_id = random.randint(1, 6)
        quantity = random.randint(1, 3)
        with self.client.post("/add-to-cart",
                              json={"product_id": product_id, "quantity": quantity},
                              catch_response=True) as resp:
            if resp.status_code == 200:
                resp.success()

    @task(1)
    def checkout(self):
        with self.client.post("/checkout", json={}, catch_response=True) as resp:
            if resp.status_code in (200, 201):
                resp.success()


class ShopLoadShape(LoadTestShape):
    """Controls user count over time based on LOCUST_PROFILE env var.

    Profiles:
      ramp  - linear ramp (default Locust behavior)
      spike - jump to 100%, hold, drop to 10%, repeat
      wave  - sinusoidal oscillation between 20% and 100%
      step  - staircase: 25% -> 50% -> 75% -> 100%
    """

    def __init__(self):
        super().__init__()
        self.profile = os.getenv("LOCUST_PROFILE", "ramp").lower()
        self.target_users = int(os.getenv("LOCUST_USERS", "100"))
        self.spawn_rate = int(os.getenv("LOCUST_SPAWN_RATE", "5"))

    def tick(self):
        run_time = self.get_run_time()

        if self.profile == "ramp":
            return (self.target_users, self.spawn_rate)

        if self.profile == "spike":
            cycle = 180
            pos = run_time % cycle
            if pos < 120:
                users = self.target_users
            else:
                users = max(1, int(self.target_users * 0.1))
            return (users, self.target_users)

        if self.profile == "wave":
            cycle = 180
            fraction = 0.6 + 0.4 * math.sin(2 * math.pi * run_time / cycle)
            users = max(1, int(self.target_users * fraction))
            return (users, max(1, self.target_users // 10))

        if self.profile == "step":
            steps = [
                (120, 0.25),
                (240, 0.50),
                (360, 0.75),
                (480, 1.00),
            ]
            fraction = 1.0
            for threshold, frac in steps:
                if run_time < threshold:
                    fraction = frac
                    break
            users = max(1, int(self.target_users * fraction))
            return (users, self.target_users)

        return None
